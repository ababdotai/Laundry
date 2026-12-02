"""Edit reviewed OOXML text in its original package. No Office automation or image decoding."""

import bisect
import io
import posixpath
import re
import sys
import zipfile
import zlib
from collections import defaultdict
from functools import lru_cache
from pathlib import Path
from urllib.parse import unquote

from documents import Problem, Unsupported

libraries = Path(__file__).with_name("OfficeLibraries")
if libraries.is_dir():
    sys.path.insert(0, str(libraries))
from lxml import etree as ET

BASE = "http://schemas.openxmlformats.org/"
STRICT = "http://purl.oclc.org/ooxml/"
W = "wordprocessingml/main"
A = "drawingml/main"
S = "spreadsheetml/main"
C = "drawingml/chart"
MIME = {"docx": "wordprocessingml.document", "xlsx": "spreadsheetml.sheet", "pptx": "presentationml.presentation"}
INVALID = "Office 文件损坏或结构无法读取。请用 Office 重新另存后再试。"
OPAQUE = "文件含有暂时无法检查的嵌入对象、外部数据或签名。请在 Office 中移除该对象后再试。"
REFERENCE = "要脱敏的内容参与公式、工作表名或内部引用。请先在 Office 中修改该值，以保留引用关系。"
RESIDUAL = "复核发现所选内容仍在副本中。请检查原文中的重复项或调整处理方式。"
LIMIT = "Office 文件加密或解压后过大。请先解密或拆分文件。"
XML_SPACE = "{http://www.w3.org/XML/1998/namespace}space"


@lru_cache(maxsize=128)
def tags(ns, name):
    return frozenset(("{" + BASE + ns.replace("/", "/2006/", 1) + "}" + name, "{" + STRICT + ns + "}" + name))


def local(node):
    return ET.QName(node).localname if isinstance(node.tag, str) else ""


def read_xml(data):
    root = ET.fromstring(
        data,
        ET.XMLParser(
            resolve_entities=False, load_dtd=False, no_network=True, remove_comments=False, remove_pis=False
        ),
    )
    if root.getroottree().docinfo.doctype:
        raise Unsupported(INVALID)
    return root


def parent_part(rels):
    if rels == "_rels/.rels":
        return ""
    folder, name = posixpath.split(rels)
    return posixpath.join(posixpath.dirname(folder), name.removesuffix(".rels"))


def target_path(owner, target):
    return posixpath.normpath(posixpath.join(posixpath.dirname(owner), unquote(target))).lstrip("/")


def distribute(chunks, edits):
    """Apply source character ranges without moving the surrounding text between styled runs."""
    ends = []
    end = 0
    for text in chunks:
        end += len(text)
        ends.append(end)
    result = list(chunks)
    for start, stop, replacement in reversed(edits):
        first = bisect.bisect_right(ends, start)
        last = bisect.bisect_left(ends, stop)
        for i in range(first, last + 1):
            offset = ends[i] - len(chunks[i])
            left = max(0, start - offset)
            right = min(len(chunks[i]), stop - offset)
            result[i] = result[i][:left] + (replacement if i == first else "") + result[i][right:]
    return result


class Office:
    def __init__(self, kind, data, add, budget, depth=0):
        self.data = data
        self.roots = {}
        self.removed = set()
        self.member_names = []
        self.dirty = set()
        self.bindings = []
        self.sections = []
        self.nested = {}
        self.sheet_names = []
        self.has_images = False
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            infos = archive.infolist()
            self.member_names = archive.namelist()
            budget[0] -= sum(i.file_size for i in infos)
            budget[1] -= len(infos)
            if min(budget) < 0 or any(i.flag_bits & 1 for i in infos):
                raise Unsupported(LIMIT)
            if len({i.filename for i in infos}) != len(infos):
                raise Unsupported(INVALID)
            for info in infos:
                name = info.filename
                if name.startswith("/") or ".." in name.split("/") or "\\" in name:
                    raise Unsupported(INVALID)
                if name.startswith("customXml/") and re.fullmatch(r"customXml/item[0-9]+\.xml", name):
                    custom = read_xml(archive.read(info))
                    if local(custom) != "Sources" or len(custom) or (custom.text or "").strip():
                        raise Unsupported(OPAQUE)
                if name.startswith("docProps/") or name.startswith("customXml/") or "/printerSettings/" in name:
                    self.removed.add(name)
                elif name.startswith("_xmlsignatures/") or "vbaproject" in name.lower():
                    raise Unsupported(OPAQUE)
                elif name.endswith((".xml", ".rels", ".vml")):
                    if info.file_size > 20 * 1024**2:
                        raise Unsupported(LIMIT)
                    tree = self.roots[name] = read_xml(archive.read(info))
                    if tree.getprevious() is not None or tree.getnext() is not None:
                        self.dirty.add(name)
                elif "/media/" in name and name.lower().endswith(
                    (".png", ".jpg", ".jpeg", ".gif", ".bmp", ".tif", ".tiff", ".webp", ".emf", ".wmf", ".svg")
                ):
                    self.has_images = True
                elif "/embeddings/" in name and name.lower().endswith(".xlsx") and depth == 0:
                    self.nested[name] = Office("xlsx", archive.read(info), add, budget, depth + 1)
                elif not info.is_dir():
                    raise Unsupported(OPAQUE)

        types = self.roots["[Content_Types].xml"]
        main = None
        dropped_ids = defaultdict(set)
        for path, root in self.roots.items():
            if not path.endswith(".rels"):
                continue
            owner = parent_part(path)
            for rel in list(root):
                typ = rel.attrib["Type"].rsplit("/", 1)[-1]
                target = rel.attrib["Target"]
                if rel.get("TargetMode") == "External":
                    if typ != "hyperlink":
                        raise Unsupported(OPAQUE)
                    continue
                dest = target_path(owner, target)
                if not owner and typ == "officeDocument":
                    main = dest
                if typ == "thumbnail" or dest in self.removed:
                    self.removed.add(dest)
                    dropped_ids[owner].add(rel.attrib["Id"])
                    root.remove(rel)
                    self.dirty.add(path)
        expected = "application/vnd.openxmlformats-officedocument." + MIME[kind] + ".main+xml"
        if main not in self.roots or not any(
            n.get("PartName") == "/" + main and n.get("ContentType") == expected for n in types
        ):
            raise Unsupported("Office 内容与扩展名不符，或文件包含宏。请另存为标准 DOCX、XLSX 或 PPTX。")
        for part in list(types):
            if part.get("PartName", "").lstrip("/") in self.removed:
                types.remove(part)
                self.dirty.add("[Content_Types].xml")
        self.hidden_styles = self.word_hidden_styles() if kind == "docx" else set()
        # Main content comes first in the review and comparison.
        for path in [main, *(p for p in self.roots if p != main)]:
            if path in self.removed or path == "[Content_Types].xml":
                continue
            self.inspect(path, self.roots[path], add, dropped_ids[path])

    def word_hidden_styles(self):
        styles = {}
        for root in self.roots.values():
            if root.tag not in tags(W, "styles"):
                continue
            for style in root:
                if style.tag not in tags(W, "style"):
                    continue
                ns = style.tag.rsplit("}", 1)[0] + "}"
                parent = style.find(ns + "basedOn")
                hidden = any(self.hidden_property(n) for n in style.findall(ns + "rPr/*"))
                styles[style.get(ns + "styleId")] = (
                    hidden,
                    parent.get(ns + "val") if parent is not None else None,
                )
        result = set()
        for key in styles:
            seen = set()
            name = key
            while name in styles and name not in seen:
                seen.add(name)
                enabled, name = styles[name]
                if enabled:
                    result.add(key)
                    break
        return result

    @staticmethod
    def hidden_property(node):
        return local(node) in ("vanish", "webHidden", "specVanish") and next(
            iter(node.attrib.values()), "1"
        ) not in ("false", "0", "off")

    def inspect(self, path, root, add, removed_ids):
        indexes = []
        owned = set()

        def bind(nodes, *, attr=None, protected=False, cell=None):
            nodes = tuple(nodes)
            if not nodes:
                return
            chunks = [n.get(attr, "") if attr else n.text or "" for n in nodes]
            idx = add("".join(chunks))
            self.bindings.append((idx, path, nodes, attr, protected, cell, chunks))
            indexes.append(idx)
            if not attr:
                owned.update(nodes)
            return idx

        for node in list(root.iterdescendants()):
            tag = local(node)
            if not tag:
                node.getparent().remove(node)
                self.dirty.add(path)
                continue
            if tag == "fldSimple" and any(
                re.search(r"\b(?:DOCPROPERTY|DOCVARIABLE)\b", value, re.I) for value in node.attrib.values()
            ):
                raise Unsupported(OPAQUE)
            if tag in {"dataBinding", "altChunk", "oleObject", "connection", "externalBook"}:
                raise Unsupported(OPAQUE)
            if node.tag in tags(W, "del") | tags(W, "moveFrom") or (
                tag.endswith("PrChange")
                and node.tag.startswith(("{" + BASE + "wordprocessingml", "{" + STRICT + "wordprocessingml"))
            ):
                node.getparent().remove(node)
                self.dirty.add(path)
                continue
            for key, val in list(node.attrib.items()):
                q = ET.QName(key)
                if q.localname in ("author", "initials") and q.namespace and "wordprocessingml" in q.namespace:
                    node.set(key, "Reviewer" if q.localname == "author" else "")
                    self.dirty.add(path)
                if (
                    q.localname == "id"
                    and q.namespace
                    and q.namespace.endswith("/relationships")
                    and val in removed_ids
                ):
                    del node.attrib[key]
                    self.dirty.add(path)

        instructions = "".join(n.text or "" for n in root.iter() if n.tag in tags(W, "instrText"))
        if re.search(r"\b(?:DOCPROPERTY|DOCVARIABLE)\b", instructions, re.I):
            raise Unsupported(OPAQUE)

        word_p, draw_p = tags(W, "p"), tags(A, "p")
        text_tags = tags(W, "t") | tags(A, "t") | tags(S, "t")
        containers = word_p | draw_p | tags(S, "si") | tags(S, "is") | tags(S, "text")
        breaks = tags(W, "tab") | tags(W, "br") | tags(W, "cr") | tags(A, "br")

        def collect(el, nodes, hidden):
            if el.tag in tags(W, "r"):
                ns = el.tag.rsplit("}", 1)[0] + "}"
                props = el.find(ns + "rPr")
                if props is not None and any(
                    self.hidden_property(n) or (local(n) == "rStyle" and n.get(ns + "val") in self.hidden_styles)
                    for n in props
                ):
                    nodes = hidden

            for child in el:
                if child.tag in containers:
                    continue  # nested text boxes have their own paragraphs
                if child.tag in text_tags:
                    nodes.append(child)
                elif child.tag in tags(S, "rPh"):
                    collect(child, hidden, hidden)
                elif child.tag in breaks:
                    bind(nodes)
                    nodes.clear()
                else:
                    collect(child, nodes, hidden)

        for node in root.iter():
            if node.tag in containers:
                nodes = []
                hidden = []
                collect(node, nodes, hidden)
                bind(nodes)
                bind(hidden)

        for node in root.iter():
            tag = local(node)
            if not tag:
                continue
            if tag == "Relationship":
                if node.get("TargetMode") == "External":
                    bind([node], attr="Target")
                continue
            if node.tag in tags(S, "c"):
                is_formula = any(local(ch) == "f" for ch in node)
                for value in node:
                    if local(value) == "v":
                        owned.add(value)
                        if node.get("t") != "s" and (value.text is not None or node.get("t") == "str"):
                            bind([value], protected=is_formula, cell=node)
            if node.tag in tags(S, "sheet"):
                self.sheet_names.append((bind([node], attr="name"), node.get("name")))
            if tag in ("person", "cmAuthor", "author"):
                for key in ("displayName", "name", "initials", "userId", "email"):
                    if key in node.attrib:
                        bind([node], attr=key)
            if tag in ("cNvPr", "docPr") and "name" in node.attrib:
                bind([node], attr="name")
            if tag == "s" and "v" in node.attrib and "pivotCache" in path:
                bind([node], attr="v")
            if tag == "numFmt" and '"' in node.get("formatCode", ""):
                bind([node], attr="formatCode", protected=True)
            if tag == "fldSimple":
                for key in node.attrib:
                    if ET.QName(key).localname == "instr":
                        bind([node], attr=key, protected=True)
            for key in ("descr", "title", "tooltip"):
                if key in node.attrib:
                    bind([node], attr=key)
            if node in owned or len(node) or node.text is None or not node.text.strip():
                continue
            if tag in ("author",) and "/comments" in path:
                node.text = "Reviewer"
                self.dirty.add(path)
            elif tag in ("f", "definedName", "instrText", "formula", "formula1", "formula2"):
                # Identifiers are structure. Review literal strings and verify the complete formula before delivery.
                if '"' in node.text:
                    bind([node], protected=True)
            elif tag in ("t", "v", "text", "delText", "lpwstr") or (
                path.endswith(".vml") and tag in ("div", "span")
            ):
                bind([node])
        if indexes:
            self.sections.append((path, indexes))

    def comparison(self, values):
        return "\n\n".join(
            [
                *(obj.comparison(values) for obj in self.nested.values()),
                *("\n".join([path, *(values[i] for i in indices)]) for path, indices in self.sections),
            ]
        )

    def prepare_values(self, values):
        for nested in self.nested.values():
            nested.prepare_values(values)
        occupied = {old.casefold() for _, old in self.sheet_names}
        for number, (idx, old) in enumerate(self.sheet_names, 1):
            if old == values[idx]:
                continue
            # Changing a referenced name also changes the meaning of formulas, pivot sources
            # and internal links. Leave those cases to the author in Office.
            needles = {old.casefold(), old.replace("'", "''").casefold()}
            for root in self.roots.values():
                for node in root.iter():
                    content = []
                    if local(node) in ("f", "definedName", "formula", "formula1", "formula2", "script"):
                        content.append(node.text or "")
                    content.extend(
                        v
                        for k, v in node.attrib.items()
                        if local(node) != "sheet"
                        and ET.QName(k).localname in ("sheet", "location", "refersTo", "Target")
                    )
                    if any(n in unquote(v).casefold() for n in needles for v in content):
                        raise Problem(REFERENCE)
            occupied.discard(old.casefold())
            name = values[idx].translate(str.maketrans({"[": "［", "]": "］"})).strip("'")
            if not name:
                name = f"Sheet{number}"
            name = name[:31].rstrip("'")
            if name.casefold() in occupied:
                raise Problem(REFERENCE)
            occupied.add(name.casefold())
            values[idx] = name

    def render(self, values, edits=None):
        changed = set(self.dirty)
        undo = []
        try:
            for idx, path, nodes, attr, protected, cell, chunks in self.bindings:
                old = "".join(chunks)
                new = values[idx]
                if new == old:
                    continue
                if protected:
                    raise Problem(REFERENCE)
                if edits is None:
                    ranges = [(0, len(old), new)]
                else:
                    ranges = edits[idx]
                texts = [new] if len(nodes) == 1 else distribute(chunks, ranges)
                changed.add(path)
                for node, value, prior in zip(nodes, texts, chunks):
                    if value == prior:
                        continue
                    undo.append((node, node.text, dict(node.attrib)))
                    if attr:
                        node.set(attr, value)
                    else:
                        node.text = value
                        if value and (value[0].isspace() or value[-1].isspace()):
                            node.set(XML_SPACE, "preserve")
                if cell is not None:
                    undo.append((cell, cell.text, dict(cell.attrib)))
                    cell.set("t", "str")
            out = io.BytesIO()
            with (
                zipfile.ZipFile(io.BytesIO(self.data)) as src,
                zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as dst,
            ):
                for info in src.infolist():
                    name = info.filename
                    if name in self.removed:
                        continue
                    if name in self.nested:
                        data = self.nested[name].render(values, edits)
                    elif name in changed:
                        data = ET.tostring(self.roots[name], encoding="UTF-8", xml_declaration=True)
                    else:
                        data = src.read(info)
                    dst.writestr(name, data)
            return out.getvalue()
        finally:
            for node, text, attrs in reversed(undo):
                node.text = text
                node.attrib.clear()
                node.attrib.update(attrs)

    def verify(self, secrets):
        """Catch copies in attributes, field codes and caches outside editable text, including URL encoding."""
        if not secrets:
            return
        for obj in self.nested.values():
            obj.verify(secrets)
        filenames = "\0".join(unquote(name) for name in self.member_names if name not in self.removed)
        if any(secret in filenames for secret in secrets):
            raise Problem(RESIDUAL)
        for name, root in self.roots.items():
            if name in self.removed:
                continue
            text = "\0".join(
                unquote(value)
                for node in root.iter()
                for value in (node.text, node.tail, *node.attrib.values())
                if value
            )
            if any(secret in text for secret in secrets):
                raise Problem(RESIDUAL)


def read_office(kind, data, add):
    try:
        if data.startswith(b"\xd0\xcf\x11\xe0"):
            raise Unsupported("Office 文件已加密或使用旧版格式。请另存为未加密的 DOCX、XLSX 或 PPTX。")
        return Office(kind, data, add, [64 * 1024**2, 4096])
    except Problem:
        raise
    except (
        ValueError,
        KeyError,
        IndexError,
        OverflowError,
        RecursionError,
        zipfile.BadZipFile,
        NotImplementedError,
        zlib.error,
        ET.XMLSyntaxError,
    ) as exc:
        raise Unsupported(INVALID) from exc
