"""Range producers. All offsets are Python Unicode code points in decoded text."""
import math
import re
from pathlib import Path

FIELDS = {
    "person": "full names of individual people",
    "address": "private street or residential mailing addresses, including the house number",
    "phone": "personal telephone numbers",
    "email": "email addresses",
    "identity": "government-issued personal identification numbers",
    "account": "financial account numbers, payment card numbers or private account identifiers",
    "credential": "secret values of passwords, authentication tokens, private keys or API keys",
}

# Locate is trained on extraction labels. Positive classification and a failed
# long-form extraction can coexist, so retry high-confidence empty fields once.
EXTRACTION = dict(FIELDS, address="Full street and postal addresses, including house numbers, city, state and ZIP code.")
SHORT_LABELS = dict(person="Person name", address="Mailing address", phone="Phone number",
                    email="Email address", identity="Personal identification number",
                    account="Account number", credential="Password or secret token")


def luhn(value):
    digits = [int(c) for c in value if c.isascii() and c.isdigit()]
    if not 13 <= len(digits) <= 19 or len(set(digits)) < 2:
        return False
    for i in range(len(digits) - 2, -1, -2):
        digits[i] = digits[i] * 2 - (9 if digits[i] >= 5 else 0)
    return sum(digits) % 10 == 0


def cn_id(value):
    from datetime import date
    try:
        date(int(value[6:10]), int(value[10:12]), int(value[12:14]))
    except ValueError:
        return False
    weights = (7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2)
    return "10X98765432"[sum(int(a)*b for a, b in zip(value[:17], weights)) % 11] == value[-1].upper()


RULES = [
    ("email", r"(?<![a-zA-Z0-9._%+-])([a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,63})(?![a-zA-Z0-9-])", None),
    ("phone", r"(?<![0-9])((?:\+?86[ -]?)?1[3-9]\d[ -]?\d{4}[ -]?\d{4})(?![0-9])", None),
    ("phone", r"(?<![0-9])((?:\+?1[- .]?)?\(?[2-9]\d{2}\)?[- .]\d{3}[- .]\d{4})(?![0-9])", None),
    ("identity", r"(?<![0-9])([1-9][0-9]{16}[0-9Xx])(?![0-9])", cn_id),
    ("identity", r"(?<![0-9])(\d{3}-\d{2}-\d{4})(?![0-9])", None),
    ("account", r"(?<![0-9])((?:[0-9][ -]?){12,18}[0-9])(?![0-9])", luhn),
    ("credential", r"(?i)((?:sk-(?:proj-)?|gh[pousr]_|github_pat_|xox[baprs]-|AKIA)[a-z0-9_-]{12,})", None),
    ("credential", r"(?is)(-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY-----.*?-----END (?:[A-Z0-9 ]+ )?PRIVATE KEY-----)", None),
    ("credential", r"(?im)(?:password|passwd|api[_ -]?key|access[_ -]?token|secret|密码|口令)\s*[:=：]\s*[\"']?([^\s\"',;，；}\]]+)", None),
    ("person", r"(?:姓名|联系人|收件人)[ \t]*[:：=][ \t]*([\u3400-\u9fff·]{2,6})(?=[\s，。；,;]|$)", None),
    ("address", r"(?:家庭住址|住址|收件地址)[ \t]*[:：=][ \t]*([^\r\n\t,;，；。]{4,100})", None),
    ("account", r"(?i)(?:账号|帐号|账户|银行账号|account(?: number)?|iban)[ \t]*[:：=][ \t]*([A-Z0-9][A-Z0-9_.-]{3,40})", None),
]
RULES = [(k, re.compile(p), check) for k, p, check in RULES]


def rules(text):
    for category, pattern, check in RULES:
        for match in pattern.finditer(text):
            if check is None or check(match[1]):
                yield category, *match.span(1)


class Flash:
    def __init__(self, model_path):
        from decider_mlx import Decider
        self.model = Decider(Path(model_path), mode="isolated", max_length=4096, batch_tokens=4096)

    def locate(self, text):
        # Each short window overlaps its predecessor; the rules always see the whole document.
        step, size = 1200, 1450
        self.classification_passes = 0
        self.location_passes = 0
        findings, uncertain = [], set()
        for offset in range(0, len(text), step):
            chunk = text[offset:offset+size]
            if not chunk.strip():
                continue
            coarse = self.model.decide({"state": chunk, "questions": {
                k: {"type": "noul", "instructions": "Does this text contain " + v + "?"}
                for k, v in FIELDS.items()}})["answers"]
            self.classification_passes += 1
            targets = {}
            for k in FIELDS:
                score = coarse[k]["noul"]
                if not math.isfinite(score) or not 0 <= score <= 1:
                    raise ValueError("Invalid model probability")
                if score >= 0.15:
                    targets[k] = {"type": "locate", "instructions": EXTRACTION[k]}
            if targets:
                fine = self.model.decide({"state": chunk, "questions": targets})["answers"]
                self.location_passes += 1
                retry = {k: {"type": "locate", "instructions": SHORT_LABELS[k]} for k in targets
                         if not fine[k]["spans"] and coarse[k]["noul"] >= 0.65}
                if retry:
                    fine.update(self.model.decide({"state": chunk, "questions": retry})["answers"])
                    self.location_passes += 1
                for k in targets:
                    spans = fine[k]["spans"]
                    if not spans and coarse[k]["noul"] >= 0.65:
                        uncertain.add(k)
                    for span in spans:
                        a, b = span["start"], span["end"]
                        if not (0 <= a < b <= len(chunk) and chunk[a:b] == span["text"]):
                            raise ValueError("Invalid model range")
                        findings.append((k, offset+a, offset+b))
            if offset + size >= len(text):
                break
        return findings, uncertain
