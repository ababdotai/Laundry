import csv
import io
import json
import os
import random
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Engine"))
os.environ.setdefault("LAUNDRY_PDF_TOOL", str(ROOT / ".build/debug/Laundry"))
from documents import Document, Problem, read_snapshot, pdf_tool
from detect import Flash, FIELDS, cn_id, luhn, rules
from worker import Review, publish, complete_repeats


class NoSpans:
    def locate(self, text):
        return [], set()


class EngineTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def wash(self, text, kind="txt", categories=None, mode="replace"):
        raw = text.encode() if isinstance(text, str) else text
        review = Review(Document(kind, raw), NoSpans(), "sample." + kind)
        [out] = publish([review], set(FIELDS if categories is None else categories), mode, self.root)
        return Path(out).read_bytes()

    def test_plain_unicode_positives_and_negative(self):
        text = "👩🏽‍💻项目：雪\n姓名：林小禾\n邮箱：a@b.test\n电话：13800001234\n密码：Test!code77"
        got = self.wash(text).decode()
        for v in ("林小禾", "a@b.test", "13800001234", "Test!code77"):
            self.assertNotIn(v, got)
        self.assertIn("👩🏽‍💻项目：雪", got)
        self.assertEqual(self.wash("周五检查样稿。"), "周五检查样稿。".encode())

    def test_checksums(self):
        self.assertTrue(luhn("4111 1111 1111 1111"))
        self.assertFalse(luhn("4111 1111 1111 1112"))
        self.assertTrue(cn_id("11010519491231002X"))
        self.assertFalse(cn_id("110105194912310021"))
        self.assertFalse(cn_id("11010519999931002X"))
        self.assertIn("[ACCOUNT_", self.wash("4111 1111 1111 1111").decode())

    def test_multi_file_consistency_and_permissions(self):
        docs = [Review(Document("txt", b"abc@example.test"), NoSpans(), "sample.txt") for _ in range(3)]
        out = [Path(s) for s in publish(docs, {"email"}, "replace", self.root)]
        self.assertEqual(len(set(out)), 3)
        self.assertEqual({p.name for p in out}, {"sample（脱敏版）.txt"})
        self.assertEqual(len({p.read_bytes() for p in out}), 1)
        self.assertEqual(stat.S_IMODE(out[0].stat().st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(out[0].parent.stat().st_mode), 0o700)

    def test_output_names_preserve_unicode_dotfiles_extension_and_batch(self):
        names = [".原稿.v1.MARKDOWN", "甲/合同.MD", "乙/合同.MD", "team-report.txt"]
        reviews = [Review(Document("md", str(i).encode()), NoSpans(), name) for i, name in enumerate(names)]
        for language, suffix in [("zh", "（脱敏版）"), ("en", "(Sanitized)")]:
            with self.subTest(language=language):
                copies = [Path(p) for p in publish(reviews, set(), "replace", self.root, language=language)]
                self.assertEqual([p.name for p in copies], [f".原稿.v1{suffix}.MARKDOWN", f"合同{suffix}.MD",
                                                            f"合同{suffix}.MD", f"team-report{suffix}.txt"])
                self.assertEqual([p.read_text() for p in copies], ["0", "1", "2", "3"])

    def test_overlong_copy_name_rolls_back_batch(self):
        reviews = [Review(Document("txt", b"ok"), NoSpans(), name) for name in ("first.txt", "a"*251 + ".txt")]
        with self.assertRaisesRegex(Problem, "文件名过长"):
            publish(reviews, set(), "replace", self.root)
        self.assertEqual(list(self.root.iterdir()), [])

    def test_selective_and_delete(self):
        self.assertEqual(self.wash("a@b.test 13800001234", categories=["phone"], mode="remove"), b"a@b.test ")
        self.assertEqual(self.wash("a@b.test", categories=[]), b"a@b.test")

    def test_preserves_utf16_and_bom(self):
        text = "前缀\r\na@b.test\r\n"
        for encoding in ("utf-16", "utf-8-sig"):
            read = self.wash(text.encode(encoding)).decode(encoding)
            self.assertEqual(read, "前缀\r\n[EMAIL_1]\r\n")

    def test_json_escaped_keys_scalars_and_precision(self):
        raw = br'{"a\u0040b.test":"alice\u0040example.test","id":13800001234,"keep":1.234567890123456789e30,"list":[true,null,0]}'
        result = self.wash(raw, "json")
        value = json.loads(result)
        self.assertNotIn("a@b.test", value)
        self.assertIn("1.234567890123456789e30", result.decode())
        self.assertTrue(value["id"].startswith("[PHONE_"))
        self.assertEqual(value["list"], [True, None, 0])

    def test_json_rejects_invalid_and_duplicate_keys(self):
        for bad in ('{"a": NaN}', '{"a":1,"a":2}', '["unclosed]', '"\\ud800"'):
            with self.subTest(bad=bad), self.assertRaises(Problem):
                self.wash(bad, "json")

    def test_json_rollback_after_key_collision(self):
        with self.assertRaises(Problem):
            self.wash('{"a@b.test":1,"b@c.test":2}', "json", mode="remove")
        self.assertEqual(list(self.root.iterdir()), [])

    def test_csv_embedded_newlines_and_quotes(self):
        raw = 'name,note,contact\r\n"Lee, Casey","one\r\n""two""",a@b.test\r\n'
        rows = list(csv.reader(io.StringIO(self.wash(raw, "csv").decode(), newline="")))
        self.assertEqual(rows[1], ["Lee, Casey", 'one\r\n"two"', "[EMAIL_1]"])

    def test_csv_delimiters_and_empty_fields(self):
        for sep in [",", ";", "\t"]:
            raw = sep.join(["one", "two", "three"]) + "\n" + sep.join(["好", "", "a@b.test"]) + "\n"
            got = self.wash(raw, "csv").decode()
            self.assertEqual(list(csv.reader(io.StringIO(got), delimiter=sep))[1], ["好", "", "[EMAIL_1]"])

    def test_invalid_texts_and_limits(self):
        for raw in (b"\x00binary", b"\xff", b"x"*160001):
            with self.assertRaises(Problem): self.wash(raw)
        wrong = self.root / "hello.docx"
        wrong.write_bytes(b"x")
        with self.assertRaises(Problem): read_snapshot(wrong)
        link = self.root / "symlink.txt"
        link.symlink_to(wrong)
        with self.assertRaises(Problem): read_snapshot(link)
        with self.assertRaises(Problem): read_snapshot(self.root / "gone.txt")

    def test_snapshot_source_change(self):
        src = self.root / "person-a@b.test.txt"
        src.write_bytes(b"a@b.test")
        review = Review(Document(*read_snapshot(src)), NoSpans(), src.name)
        src.write_bytes(b"new unreviewed contents")
        comparisons = []
        [url] = publish([review], {"email"}, "replace", self.root, comparisons=comparisons)
        self.assertEqual(comparisons, [{"before": "a@b.test", "after": "[EMAIL_1]"}])
        self.assertEqual(Path(url).name, "person-a@b.test（脱敏版）.txt")
        self.assertEqual(Path(url).read_bytes(), b"[EMAIL_1]")
        self.assertEqual(src.read_bytes(), b"new unreviewed contents")

    def test_overlap_and_invalid_wash_request(self):
        class Multi:
            def locate(self, text):
                return [("person", 1, 7), ("address", 4, 9)], set()
        review = Review(Document("txt", b"xABCDEFGHy"), Multi(), "sample.txt")
        [out] = publish([review], {"person", "address"}, "remove", self.root)
        self.assertEqual(Path(out).read_bytes(), b"xy")
        with self.assertRaises(Problem): publish([review], {"bogus"}, "remove", self.root)

    def test_known_name_in_a_second_file_with_no_context(self):
        class Located:
            def locate(self, text): return [("person", 0, 4)], set()
        a = Review(Document("txt", b"Amir signed."), Located(), "named.txt")
        b = Review(Document("txt", b"Amir vs Amira."), NoSpans(), "sample.txt")
        complete_repeats([a, b])
        self.assertEqual(b.hits, {(0, 0, 4, "person")})
        # An ambiguous remaining substring makes the current verifier stop safely.
        b = Review(Document("txt", b"Amir only."), NoSpans(), "sample.txt")
        complete_repeats([a, b])
        files = publish([a, b], {"person"}, "replace", self.root)
        self.assertEqual(Path(files[1]).read_bytes(), b"[PERSON_1] only.")

    def test_no_partial_batch_if_second_document_fails(self):
        class FirstOnly:
            def locate(self, text): return [("person", 0, 4)], set()
        a = Review(Document("md", b"a@b.test"), NoSpans(), "sample.txt")
        b = Review(Document("md", b"Amir and Amir"), FirstOnly(), "named.md")
        with self.assertRaises(Problem): publish([a,b], {"person", "email"}, "replace", self.root)
        self.assertFalse(list(self.root.iterdir()))

    def test_pdf_rebuilt_and_empty_after_removal(self):
        secret = "alice@example.test"
        src = pdf_tool("render", json.dumps(["第一行你好 " + secret, "plain second page"]).encode())
        out = self.wash(src, "pdf")
        self.assertNotEqual(src, out)
        result = json.loads(pdf_tool("extract", out))
        self.assertIn("第一行你好", result[0])
        self.assertNotIn(secret, "".join(result))
        blank = self.wash(pdf_tool("render", json.dumps([secret]).encode()), "pdf", mode="remove")
        self.assertFalse("".join(json.loads(pdf_tool("verify", blank))).strip())

    def test_100_seeded_json_and_csv_roundtrips(self):
        rng = random.Random(457)
        for i in range(100):
            parts = ["a,b", '"q"', "🙂", "换行\n下一行", "a@b.test", "", "ß"]
            row = [rng.choice(parts) for _ in range(rng.randint(1, 6))]
            raw = json.dumps({"row": row}, ensure_ascii=(i%2==0))
            result = json.loads(self.wash(raw, "json"))
            self.assertEqual(result["row"], [x.replace("a@b.test", "[EMAIL_1]") for x in row])
            out = io.StringIO(newline="")
            csv.writer(out).writerows([["column"+str(n) for n in range(len(row))], row])
            values = list(csv.reader(io.StringIO(self.wash(out.getvalue(), "csv").decode(), newline="")))
            self.assertEqual(values[1], result["row"])

    def test_worker_fails_closed_without_weights(self):
        src = self.root / "sample.txt"
        src.write_text("Unreviewed sample.")
        env = dict(os.environ, LAUNDRY_MODEL=str(self.root/"absent"),
                   LAUNDRY_OUTPUT=str(self.root/"outputs"), HOME=str(self.root))
        result = subprocess.run([sys.executable, str(ROOT/"Engine/worker.py")], env=env,
            input=json.dumps({"paths":[str(src)]})+"\n", text=True, capture_output=True, timeout=30)
        self.assertNotEqual(result.returncode, 0)
        events = [json.loads(line) for line in result.stdout.splitlines() if line.startswith("{")]
        self.assertEqual(events[-1]["type"], "error")
        self.assertNotIn("ready", [e["type"] for e in events])
        self.assertFalse((self.root/"outputs").exists())
        self.assertNotIn("Unreviewed sample.", result.stdout + result.stderr)

    def test_batch_rejected_before_model_load(self):
        result = subprocess.run([sys.executable, str(ROOT/"Engine/worker.py")],
            input=json.dumps({"paths":["file.txt"]*17})+"\n", text=True, capture_output=True)
        self.assertEqual(json.loads(result.stdout)["type"], "error")

    def test_chunk_boundary_and_invalid_span_protocol(self):
        class Stub:
            calls = []
            def decide(self, req):
                self.calls.append(req)
                state = req["state"]
                if next(iter(req["questions"].values()))["type"] == "noul":
                    return {"answers": {k: {"noul": 0.9 if k == "person" else 0.03} for k in FIELDS}}
                a = state.find("Casey")
                spans = [] if a < 0 else [dict(start=a, end=a+5, text="Casey")]
                return {"answers": {"person": {"spans": spans}}}
        flash = Flash.__new__(Flash)
        flash.model = Stub()
        text = "a"*1448 + "Casey" + "x"*100
        hits, _ = flash.locate(text)
        self.assertEqual(hits, [("person", 1448, 1453)])
        self.assertEqual(len(flash.model.calls), 5)
        self.assertEqual((flash.classification_passes, flash.location_passes), (2, 3))

if __name__ == "__main__":
    unittest.main()
