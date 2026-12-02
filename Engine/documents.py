"""Decode file contents into addressable text, then rebuild only the reviewed snapshot."""
import bisect
import csv
import io
import json
import os
import re
import stat
import subprocess
from dataclasses import dataclass
from pathlib import Path

MAX_BYTES = 12 * 1024 * 1024
MAX_CHARS = 160_000
OFFICE = {"docx", "xlsx", "pptx"}
EXTENSIONS = {"txt", "md", "markdown", "csv", "json", "pdf"} | OFFICE


class Problem(ValueError):
    """A message safe to display to the person using the app."""


class Unsupported(Problem):
    """The supplied file cannot be washed in its current format."""


def pdf_tool(operation, data):
    try:
        process = subprocess.run([os.environ["LAUNDRY_PDF_TOOL"], "--pdf", operation],
                                 input=data, capture_output=True, timeout=45)
    except (OSError, subprocess.TimeoutExpired, KeyError) as exc:
        raise Problem("PDF 处理器无法完成本次操作。") from exc
    if process.returncode:
        message = process.stderr.decode("utf-8", "replace")[:250] or "PDF 无法读取。"
        raise (Unsupported if operation == "extract" else Problem)(message)
    return process.stdout


@dataclass
class Slot:
    text: str
    start: int


class Document:
    def __init__(self, kind, data, *, verifying=False):
        self.kind = kind
        self.slots = []
        self.parts = []
        self.length = 0
        self.layout = []
        self.encoding = "utf-8"
        if kind in OFFICE:
            from office import read_office
            def add(text, separator="\n"):
                index = self.slot(text)
                self.literal(separator)
                if not verifying and self.length > MAX_CHARS:
                    raise Problem("单文件上限为 16 万个字符，请分段后检查。")
                return index
            self.office = read_office(kind, data, add)
            if not verifying and not self.office.has_images and not any(slot.text.strip() for slot in self.slots):
                raise Unsupported("Office 文件没有可读取的正文或单元格。图片文字请先做 OCR。")
        elif kind == "pdf":
            pages = json.loads(pdf_tool("verify" if verifying else "extract", data))
            for page in pages:
                self.slot(page)
                self.literal("\n\n")
        else:
            if data.startswith((b"\xff\xfe", b"\xfe\xff")):
                self.encoding = "utf-16"
            elif data.startswith(b"\xef\xbb\xbf"):
                self.encoding = "utf-8-sig"
            try:
                text = data.decode(self.encoding)
            except UnicodeError as exc:
                raise Problem("文本编码无法读取。请先另存为 UTF-8 或带 BOM 的 UTF-16。") from exc
            if re.search(r"[\x00-\x08\x0b\x0e-\x1f]", text):
                raise Unsupported("文件包含二进制控制字符，无法作为文本检查。")
            if len(text) > MAX_CHARS and not verifying:
                raise Problem("单文件上限为 16 万个字符，请分段后检查。")
            if kind == "json":
                self.parse_json(text)
            elif kind == "csv":
                self.parse_csv(text)
            else:
                self.slot(text)
        self.surface = "".join(self.parts)
        if len(self.surface) > MAX_CHARS and not verifying:
            raise Problem("单文件上限为 16 万个字符，请分段后检查。")
        if kind in {"xlsx", "pptx"}:
            self.comparison_text = self.office.comparison([s.text for s in self.slots])
        elif kind == "docx":
            self.comparison_text = self.surface
        else:
            self.comparison_text = "\n\n".join(pages) if kind == "pdf" else text
        self.ends = [s.start + len(s.text) for s in self.slots]

    def literal(self, text):
        self.parts.append(text)
        self.length += len(text)

    def slot(self, text):
        self.slots.append(Slot(text, self.length))
        self.literal(text)
        return len(self.slots) - 1

    def parse_json(self, text):
        def unique(pairs):
            if len({key for key, _ in pairs}) != len(pairs):
                raise Problem("JSON 中存在重名字段，无法可靠重建。")
            return dict(pairs)

        def invalid(_):
            raise ValueError()
        try:
            json.loads(text, object_pairs_hook=unique, parse_constant=invalid,
                       parse_float=str, parse_int=str)
        except Problem:
            raise
        except (ValueError, RecursionError) as exc:
            raise Problem("JSON 语法无效或嵌套过深。") from exc
        # Preserve formatting, number precision, duplicate array entries and member order.
        tokens = re.compile(r'"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?')
        pos = 0
        for match in tokens.finditer(text):
            gap = text[pos:match.start()]
            self.literal(gap)
            token = match.group()
            string = token.startswith('"')
            value = json.loads(token) if string else token
            if any(0xd800 <= ord(ch) <= 0xdfff for ch in value):
                raise Problem("JSON 包含无法还原为 Unicode 的字符。")
            index = self.slot(value)
            self.layout.append((gap, index, token))
            pos = match.end()
        self.tail = text[pos:]
        self.literal(self.tail)

    def parse_csv(self, text):
        try:
            try:
                dialect = csv.Sniffer().sniff(text[:8192], delimiters=",;\t")
                self.delimiter = dialect.delimiter
            except csv.Error:
                self.delimiter = ","
            for row in csv.reader(io.StringIO(text, newline=""), delimiter=self.delimiter, strict=True):
                indices = []
                for i, value in enumerate(row):
                    if i:
                        self.literal("\t")
                    indices.append(self.slot(value))
                self.layout.append(indices)
                self.literal("\n")
        except csv.Error as exc:
            raise Problem("CSV 引号或字段格式无效。") from exc

    def intersect(self, start, end):
        i = bisect.bisect_right(self.ends, start)
        while i < len(self.slots):
            slot = self.slots[i]
            if slot.start >= end:
                break
            left = max(0, start - slot.start)
            right = min(len(slot.text), end - slot.start)
            if right > left and slot.text[left:right].strip():
                yield i, left, right
            i += 1

    def render(self, values, edits=None):
        if self.kind in OFFICE:
            return self.office.render(values, edits)
        if self.kind == "pdf":
            return pdf_tool("render", json.dumps(values, ensure_ascii=False).encode())
        if self.kind == "csv":
            out = io.StringIO(newline="")
            writer = csv.writer(out, delimiter=self.delimiter)
            for row in self.layout:
                writer.writerow([values[i] for i in row])
            text = out.getvalue()
        elif self.kind == "json":
            parts = []
            for gap, i, original in self.layout:
                value = values[i]
                token = original if value == self.slots[i].text else json.dumps(value, ensure_ascii=False)
                parts.extend([gap, token])
            text = "".join(parts) + self.tail
        else:
            text = values[0]
        return text.encode(self.encoding)


def read_snapshot(path):
    kind = path.suffix[1:].lower()
    if kind not in EXTENSIONS:
        raise Unsupported("不支持这种文件格式。请选择 DOCX、XLSX、PPTX、TXT、Markdown、CSV、JSON 或文字版 PDF。")
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        with os.fdopen(fd, "rb") as stream:
            info = os.fstat(stream.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_size > MAX_BYTES:
                raise Problem("请选择小于 12 MiB 的普通文件。")
            data = stream.read(MAX_BYTES + 1)
            after = os.fstat(stream.fileno())
            if (info.st_size, info.st_mtime_ns, info.st_ctime_ns) != (after.st_size, after.st_mtime_ns, after.st_ctime_ns):
                raise Problem("文件在读取时发生了变更，请待保存完成后重试。")
            if len(data) > MAX_BYTES:
                raise Problem("文件超过 12 MiB。")
    except OSError as exc:
        raise Problem("无法读取文件。请检查读取权限并直接选择原文件。") from exc
    return kind, data
