"""One local job per process. The GUI owns stdin; closing it releases the session."""
import collections
import errno
import gc
import json
import os
import shutil
import sys
import tempfile
import unicodedata
from pathlib import Path

from documents import Document, Problem, Unsupported, read_snapshot
from detect import FIELDS, Flash, rules

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / "ThirdParty" / "Decider"))
for key in ("HF_HUB_OFFLINE", "TRANSFORMERS_OFFLINE", "HF_HUB_DISABLE_TELEMETRY",
            "HF_HUB_DISABLE_IMPLICIT_TOKEN", "TOKENIZERS_PARALLELISM"):
    os.environ[key] = "false" if key == "TOKENIZERS_PARALLELISM" else "1"


def emit(kind, **fields):
    print(json.dumps(dict(type=kind, **fields), ensure_ascii=True), flush=True)


class Review:
    def __init__(self, doc, model, source_name):
        self.source_name = Path(source_name).name
        self.doc = doc
        fine, uncertain = model.locate(doc.surface)
        self.hits = set()
        rule_spans = list(rules(doc.surface))
        self.model_spans = len(fine)
        self.rule_spans = len(rule_spans)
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

    def transform(self, selected, method, tokens, edits=None):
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
                replacement = "" if method == "remove" else tokens[key]
                if edits is not None:
                    edits[i].append((a, b, replacement))
                pieces.extend((slot.text[pos:a], replacement))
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


def publish(reviews, selected, method, root, verified=None, comparisons=None, *, language="zh"):
    if method not in {"replace", "remove"} or selected - FIELDS.keys():
        raise Problem("清洗设置无效。")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    stage = Path(tempfile.mkdtemp(prefix=".pending-", dir=root))
    files, tokens = [], {}
    suffix = "(Sanitized)" if language == "en" else "（脱敏版）"
    try:
        for n, review in enumerate(reviews, 1):
            doc = review.doc
            edits = collections.defaultdict(list) if hasattr(doc, "office") else None
            expected, secrets = review.transform(selected, method, tokens, edits)
            if edits is not None:
                doc.office.prepare_values(expected)
            data = doc.render(expected, edits)
            source = Path(review.source_name)
            name = source.stem + suffix + source.suffix
            out = stage / name
            try:
                try:
                    stream = out.open("xb")
                except FileExistsError:
                    # Same basename from different source directories. Preserve both names.
                    folder = stage / f"file-{n}"
                    folder.mkdir(mode=0o700)
                    out = folder / name
                    stream = out.open("xb")
            except OSError as exc:
                if exc.errno == errno.ENAMETOOLONG:
                    raise Problem("添加脱敏后缀后文件名过长。请缩短原文件名后重试。") from exc
                raise
            with stream:
                os.fchmod(stream.fileno(), 0o600)
                stream.write(data)
            checked = Document(doc.kind, out.read_bytes(), verifying=True)
            actual = [s.text for s in checked.slots]
            if doc.kind == "pdf":
                same = normalized("".join(expected)) == normalized("".join(actual))
            else:
                same = actual == expected
            if doc.kind in {"xlsx", "pptx"}:
                same = same and doc.office.comparison(expected) == checked.comparison_text
            if hasattr(doc, "office"):
                checked.office.verify(secrets)
            if not same:
                raise Problem("重读副本后文字不一致。没有交付任何文件。")
            surface = checked.surface
            for value in secrets:
                if value and value in surface:
                    raise Problem("复核发现所选内容仍在副本中。请检查原文中的重复项或调整处理方式。")
            if doc.kind == "csv" and [len(row) for row in checked.layout] != [len(row) for row in doc.layout]:
                raise Problem("副本的 CSV 列结构发生变化。")
            if comparisons is not None:
                comparisons.append(dict(before=doc.comparison_text, after=checked.comparison_text))
            files.append(out.relative_to(stage))
            if verified:
                verified(n, name)
        destination = root / ("wash-" + stage.name.removeprefix(".pending-"))
        stage.rename(destination)
        return [str(destination / file) for file in files]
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
    for i, raw in enumerate(paths, 1):
        emit("progress", stage="reading", index=i)
        kind, data = read_snapshot(Path(raw))
        doc = Document(kind, data)
        total += len(doc.surface)
        if total > 250_000:
            raise Problem("一批文件的文字总量超过 25 万字符，请分批检查。")
        docs.append(doc)
        emit("progress", stage="parsed", index=i, characters=len(doc.surface))
    emit("progress", stage="loading")
    model = Flash(os.environ["LAUNDRY_MODEL"])
    emit("progress", stage="loaded")
    reviews = []
    for i, doc in enumerate(docs, 1):
        emit("progress", stage="scanning", index=i)
        review = Review(doc, model, paths[i-1])
        reviews.append(review)
        emit("progress", stage="detected", index=i, modelSpans=review.model_spans,
             ruleSpans=review.rule_spans, uncertain=review.uncertain,
             classifications=model.classification_passes, localizations=model.location_passes)
    before = [len(r.hits) for r in reviews]
    complete_repeats(reviews)
    for i, (review, previous) in enumerate(zip(reviews, before), 1):
        emit("progress", stage="matched", index=i, counts=dict(collections.Counter(h[3] for h in review.hits)),
             repeats=len(review.hits) - previous)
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
    comparisons = [] if req.get("includeComparison") is True else None
    result = publish(reviews, set(wash["selected"]), wash["method"], Path(os.environ["LAUNDRY_OUTPUT"]),
                     comparisons=comparisons, language=wash.get("language", "zh"),
                     verified=lambda n, name: emit("progress", stage="verified", index=n, outputName=name))
    emit("ready", files=result, **({"comparisons": comparisons} if comparisons is not None else {}))


if __name__ == "__main__":
    try:
        run()
    except BrokenPipeError:
        pass
    except Problem as error:
        emit("error", message=str(error), unsupported=isinstance(error, Unsupported))
        sys.exit(1)
    except Exception as error:
        # Diagnostic type only. Parser and tokenizer exceptions can include private text.
        emit("error", message=f"本地引擎未完成检查（{type(error).__name__}）。请重新尝试或检查模型安装。")
        sys.exit(1)
