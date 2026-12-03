"""Offline acceptance on synthetic Chinese and English documents. Run against the built app."""
import collections
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = Path(os.environ.get("LAUNDRY_TEST_APP", ROOT / "dist/Laundry.app")) / "Contents"
RES = APP / "Resources"
AI = Path(os.environ.get("LAUNDRY_TEST_AI", RES))
ALL = ["person", "email", "phone", "address", "credential", "identity", "account"]
CASES = [
    ("brief.txt", "请联系顾南桥讨论周五的设计稿。顾南桥负责确认按钮颜色。", ["顾南桥"], ["按钮颜色"]),
    ("report.md", "### Logistics\nThe parcel for Mara Bell will arrive at 47 Maple Street, Denver tomorrow. Keep the green cover.", ["Mara Bell", "47 Maple Street"], ["green cover"]),
    ("contacts.csv", 'name,email,note\r\n"Bell, Mara",mara@example.test,"green, blue"\r\n', ["mara@example.test"], ["green, blue"]),
    ("note.json", '{"contact":"mara\\u0040example.test","phone":13800001234,"task":"confirm layout","active":true}', ["mara@example.test","13800001234"], ["confirm layout"]),
    ("handout.pdf", "联系人：林小禾\n电话：13800001234\n编号用于检查排版。", ["林小禾","13800001234"], ["排版"]),
    ("safe.txt", "Use the green cover and send the updated layout by Thursday.", [], ["green cover","Thursday"]),
    ("secret.md", "Build instructions\napi_key: sk-fixture-ABCDEFGH12345\nKeep the debug setting disabled.", ["sk-fixture-ABCDEFGH12345"], ["debug setting"]),
    ("accounts.txt", "测试账号：EXAMPLE_72\n银行卡：4111 1111 1111 1111\n请保留本句。", ["EXAMPLE_72","4111 1111 1111 1111"], ["请保留本句"]),
]

def comparison_text(file):
    if file.suffix == ".pdf":
        pages = subprocess.check_output([str(APP/"MacOS/Laundry"), "--pdf", "verify"], input=file.read_bytes())
        return "\n\n".join(json.loads(pages))
    if file.suffix in (".docx", ".xlsx", ".pptx"):
        sys.path.insert(0, str(RES/"Engine"))
        from documents import Document
        return Document(file.suffix[1:], file.read_bytes(), verifying=True).comparison_text
    return file.read_bytes().decode("utf-8")


def main():
    with tempfile.TemporaryDirectory() as folder:
        d = Path(folder)
        paths = []
        from office_fixtures import fixtures
        office = fixtures()
        cases = CASES + [("brief."+ext, data, ["casey@example.test"], [keep])
                         for (ext, data), keep in zip(office.items(), ["Keep the blue cover.", "Budget approved.", "Keep the agenda."], strict=True)]
        for filename, text, _, _ in cases:
            path = d / filename
            if path.suffix == ".pdf":
                path.write_bytes(subprocess.check_output([str(APP/"MacOS/Laundry"), "--pdf", "render"],
                                 input=json.dumps([text]).encode()))
            elif isinstance(text, bytes):
                path.write_bytes(text)
            else:
                path.write_text(text)
            paths.append(path)
        def hashes():
            return [hashlib.sha256(p.read_bytes()).hexdigest() for p in paths]
        initial = hashes()
        env = dict(HOME=str(d), PATH="/usr/bin:/bin", HF_HUB_OFFLINE="1",
                   LAUNDRY_MODEL=str(AI/"Model"), LAUNDRY_OUTPUT=str(d/"out"),
                   LAUNDRY_PDF_TOOL=str(APP/"MacOS/Laundry"))
        started = time.monotonic()
        run = subprocess.run([str(AI/"Runtime/bin/python3.13"), "-s", "-B", str(RES/"Engine/worker.py")], env=env,
            input=json.dumps({"paths": [str(p) for p in paths], "includeComparison": True}) + "\n" + json.dumps({"selected": ALL, "method": "replace", "language": "en"}) + "\n",
            text=True, capture_output=True, timeout=180)
        events = [json.loads(x) for x in run.stdout.splitlines() if x.startswith("{")]
        if not events or events[-1]["type"] != "ready":
            raise AssertionError((events[-1:] or run.stderr[-500:]))
        for stage in ("reading", "parsed", "scanning", "detected", "matched", "verified"):
            assert [e["index"] for e in events if e.get("stage") == stage] == list(range(1, len(cases)+1))
        leaks, lost = [], []
        for output, comparison, (name, _, secrets, keep) in zip(
                events[-1]["files"], events[-1]["comparisons"], cases, strict=True):
            path = Path(output)
            assert path.name == Path(name).stem + "(Sanitized)" + Path(name).suffix
            content = comparison_text(path)
            assert comparison == {"before": comparison_text(d/name), "after": content}
            if path.suffix == ".json": content = str(json.loads(content))
            print(name, content[:350])
            leaks.extend((name, value) for value in secrets if value in content)
            lost.extend((name, value) for value in keep if value not in content)
        print("Elapsed seconds",round(time.monotonic()-started,2),"Residuals",leaks,"Lost content",lost)
        assert hashes() == initial
        assert not leaks and not lost

if __name__ == "__main__": main()
