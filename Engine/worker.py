"""One local job per process. The GUI owns stdin; closing it releases the session."""
import collections
import gc
import json
import os
import shutil
import sys
import tempfile
import unicodedata
from pathlib import Path

from documents import Document, Problem, read_snapshot
from detect import FIELDS, Flash, rules

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "ThirdParty" / "Decider"))
for key in ("HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE", "HF_HUB_DISABLE_TELEMETRY",
            "HF_HUB_DISABLE_IMPLICIT_TOKEN", "TOKENIZERS_PARALLELISM"):
    os.environ[key] = "false" if key == "TOKENIZERS_PARALLELISM" else "1"


def emit(kind, **fields):
    print(json.dumps(dict(type=kind, **fields), ensure_ascii=True), flush=True)


class Review:
    def __init__(self, doc, model):
        self.doc = doc
        fine, uncertain = model.locate(doc.surface)
        self.hits = set()
        rule_spans = list(rules(doc.surface))
        for category, a, b in [*rule_spans, *fine]:
            for i, left, right in doc.intersect(a, b):
                self.hits.add((i, left, right, category))
        self.uncertain = sorted(uncertain)
        # A matched credential may also be classified in another category.
        # Keep both permissions and merge only ranges selected for this wash.
        self.samples = {}
        for i, a, b, k in sorted(self.hits):
            examples = self.samples.setdefault(k, [])
            sample = self.doc.slots[i].text[a:b]
            if len(examples) < 3 and sample[:80] not in examples:
                examples.append(sample[:80])

    def transform(self, selected, method, tokens):
        positions = collections.defaultdict(list)
        secrets = set()
        for i, a, b, k in self.hits:
            if k in selected:
                positions[i].append((a, b, k))
                secrets.add(self.doc.slots[i].text[a:b])
        values = []
        for i, slot in enumerate(self.doc.slots):
            merged = []
            for a, b, k in sorted(positions[i], key=lambda h: (h[0], -h[1], h[2])):
                if merged and a < merged[-1][1]:
                    merged[-1][1] = max(b, merged[-1][1])
                else:
                    merged.append([a, b, k])
            pieces = []
            pos = 0
            for a, b, k in merged:
                value = slot.text[a:b]
                key = k, value
                if key not in tokens:
                    tokens[key] = f"[{k.upper()}_{len(tokens)+1}]"
                pieces.extend((slot.text[pos:a], "" if method == "remove" else tokens[key]))
                pos = b
            values.append("".join(pieces) + slot.text[pos:])
        # Refuse ambiguous leftovers (e.g. another copy the model missed).
        # Check actual rebuilt data below as well, before any URL is handed to the UI.
        return values, secrets


def complete_repeats(reviews):
    """Reuse previously located values inside this batch, including files with sparse context."""
    known = collections.defaultdict(set)
    for review in reviews:
        for i, a, b, category in review.hits:
            value = review.doc.slots[i].text[a:b]
            if len(value.strip()) >= 2:
                known[value].add(category)

    def word_char(ch):
        return ch.isascii() and (ch.isalnum() or ch == "_")

    for review in reviews:
        doc = review.doc
        for value, categories in known.items():
            pos = doc.surface.find(value)
            while pos >= 0:
                end = pos + len(value)
                left_inside = pos > 0 and word_char(value[0]) and word_char(doc.surface[pos-1])
                right_inside = end < len(doc.surface) and word_char(value[-1]) and word_char(doc.surface[end])
                if not left_inside and not right_inside:
                    for i, a, b in doc.intersect(pos, end):
                        if b-a == len(value):
                            review.hits.update((i, a, b, k) for k in categories)
                pos = doc.surface.find(value, pos+len(value))


def normalized(text):
    return "".join(unicodedata.normalize("NFKC", text).split())


def publish(reviews, selected, method, root):
    if method not in {"replace", "remove"} or selected - FIELDS.keys():
        raise Problem("清洗设置无效。")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix=".pending-", dir=root))
    files, tokens = [], {}
    try:
        for n, review in enumerate(reviews, 1):
            doc = review.doc
            expected, secrets = review.transform(selected, method, tokens)
            data = doc.render(expected)
            checked = Document(doc.kind, data, verifying=True)
            actual = [s.text for s in checked.slots]
            if doc.kind == "pdf":
                same = normalized("".join(expected)) == normalized("".join(actual))
            else:
                same = actual == expected
            if not same:
                raise Problem("重读副本后文字不一致。没有交付任何文件。")
            surface = checked.surface
            for value in secrets:
                if value and value in surface:
                    raise Problem("复核发现所选内容仍在副本中。请检查原文中的重复项或调整处理方式。")
            if doc.kind == "csv" and [len(row) for row in checked.layout] != [len(row) for row in doc.layout]:
                raise Problem("副本的 CSV 列结构发生变化。")
            out = stage / f"Laundry-{n:02d}.{doc.kind}"
            with open(out, "xb") as f:
                os.chmod(out, 0o600)
                f.write(data)
            files.append(str(out))
        destination = root / ("wash-" + stage.name.removeprefix(".pending-"))
        stage.rename(destination)
        return [str(destination / Path(file).name) for file in files]
    except BaseException:
        shutil.rmtree(stage, ignore_errors=True)
        raise


def run():
    os.umask(0o077)
    req = json.loads(sys.stdin.readline())
    paths = req["paths"]
    if not 1 <= len(paths) <= 16:
        raise Problem("每次可检查 1–16 个文件。")
    docs = []
    total = 0
    for raw in paths:
        kind, data = read_snapshot(Path(raw))
        doc = Document(kind, data)
        total += len(doc.surface)
        if total > 250_000:
            raise Problem("一批文件的文字总量超过 25 万字符，请分批检查。")
        docs.append(doc)
    emit("progress", message="正在载入本地 Decider Flash…")
    model = Flash(os.environ["LAUNDRY_MODEL"])
    reviews = []
    for i, doc in enumerate(docs, 1):
        emit("progress", message=f"正在检查第 {i} / {len(docs)} 个文件…")
        reviews.append(Review(doc, model))
    complete_repeats(reviews)
    del model
    gc.collect()
    import mlx.core as mx
    mx.clear_cache()
    counts, samples, uncertain = collections.Counter(), {}, set()
    for review in reviews:
        counts.update(h[3] for h in review.hits)
        uncertain.update(review.uncertain)
        for k, texts in review.samples.items():
            samples[k] = list(dict.fromkeys(samples.get(k, []) + texts))[:3]
    emit("review", counts=dict(counts), samples=samples, uncertain=sorted(uncertain))
    line = sys.stdin.readline()
    if not line:
        return
    wash = json.loads(line)
    result = publish(reviews, set(wash["selected"]), wash["method"], Path(os.environ["LAUNDRY_OUTPUT"]))
    emit("ready", files=result)


if __name__ == "__main__":
    try:
        run()
    except BrokenPipeError:
        pass
    except Problem as error:
        emit("error", message=str(error))
        sys.exit(1)
    except Exception as error:
        # Diagnostic type only. Parser and tokenizer exceptions can include private text.
        emit("error", message=f"本地引擎未完成检查（{type(error).__name__}）。请重新尝试或检查模型安装。")
        sys.exit(1)
