"""Read selected OOXML content and write new Office packages from reviewed text only."""

import io
import posixpath
import re
import sys
import zipfile
import zlib
from pathlib import Path
from urllib.parse import unquote

from documents import Problem, Unsupported

# Split releases carry these wheels beside the worker. Developer builds use site-packages.
libraries = Path(__file__).with_name("OfficeLibraries")
if libraries.is_dir():
    sys.path.insert(0, str(libraries))
from lxml import etree as ET

NS = "http://schemas.openxmlformats.org/"
W = "{" + NS + "wordprocessingml/2006/main}"
S = "{" + NS + "spreadsheetml/2006/main}"
P = "{" + NS + "presentationml/2006/main}"
A = "{" + NS + "drawingml/2006/main}"
R = "{" + NS + "officeDocument/2006/relationships}"
PKG = "{" + NS + "package/2006/relationships}"
CT = "{" + NS + "package/2006/content-types}"
MIME = {"docx": "wordprocessingml.document", "xlsx": "spreadsheetml.sheet", "pptx": "presentationml.presentation"}
INVALID = "Office 文件损坏或结构无法读取。请用 Office 重新另存后再试。"


class Package:
    def __init__(self, archive, kind):
        self.zip = archive
        self.consumed = set()
        parts = archive.infolist()
        if (
            len(parts) > 4096
            or sum(p.file_size for p in parts) > 64 * 1024**2
            or any(p.flag_bits & 1 for p in parts)
        ):
            raise Unsupported("Office 文件加密或解压后过大。请先解密或拆分文件。")
        if len({p.filename for p in parts}) != len(parts):
            raise Unsupported(INVALID)
        self.main = self.related("", "officeDocument")[0]
        expected = "application/vnd.openxmlformats-officedocument." + MIME[kind] + ".main+xml"
        types = self.xml("[Content_Types].xml")
        if not any(
            x.get("PartName") == "/" + self.main and x.get("ContentType") == expected
            for x in types.findall(CT + "Override")
        ):
            raise Unsupported("Office 内容与扩展名不符，或文件包含宏。请另存为标准 DOCX、XLSX 或 PPTX。")

    def xml(self, path):
        info = self.zip.getinfo(path)
        if info.file_size > 20 * 1024**2:
            raise Unsupported("Office 文件加密或解压后过大。请先解密或拆分文件。")
        parser = ET.XMLParser(resolve_entities=False, load_dtd=False, no_network=True, huge_tree=False)
        root = ET.fromstring(self.zip.read(info), parser)
        if root.getroottree().docinfo.doctype:
            raise Unsupported(INVALID)
        strict = "http://purl.oclc.org/ooxml/"
        if isinstance(root.tag, str) and root.tag.startswith("{" + strict):
            namespaces = {
                strict + key: value
                for key, value in (
                    ("wordprocessingml/main", W),
                    ("spreadsheetml/main", S),
                    ("presentationml/main", P),
                    ("drawingml/main", A),
                    ("officeDocument/relationships", R),
                )
            }
            for node in root.iter():
                if not isinstance(node.tag, str):
                    continue
                tag = ET.QName(node)
                if tag.namespace in namespaces:
                    node.tag = namespaces[tag.namespace] + tag.localname
                for name in list(node.attrib):
                    attr = ET.QName(name)
                    if attr.namespace in namespaces:
                        node.set(namespaces[attr.namespace] + attr.localname, node.attrib.pop(name))
        return root

    def section(self, target):
        if target in self.consumed:
            raise Unsupported(INVALID)
        self.consumed.add(target)
        return self.xml(target)

    def relations(self, path):
        folder, name = posixpath.split(path)
        relfile = posixpath.join(folder, "_rels", name + ".rels")
        if relfile not in self.zip.NameToInfo:
            return {}
        result = {}
        for rel in self.xml(relfile).findall(PKG + "Relationship"):
            if rel.get("TargetMode", "Internal") != "Internal":
                continue
            target = posixpath.normpath(posixpath.join(folder, unquote(rel.attrib["Target"]))).lstrip("/")
            result[rel.attrib["Id"]] = (rel.attrib["Type"].rsplit("/", 1)[-1], target)
        return result

    def related(self, path, kind):
        return [target for typ, target in self.relations(path).values() if typ == kind]


def enabled(el, attr, default=False):
    return default if el is None else el.get(attr, "1").lower() not in {"0", "off", "false"}


class Word:
    def __init__(self, package, add):
        from docx import Document
        from docx.text.paragraph import Paragraph

        self.output = Document()
        self.paragraphs = []
        styles = package.related(package.main, "styles")
        styles = package.xml(styles[0]) if styles else ET.Element(W + "styles")
        by_id = {s.get(W + "styleId"): s for s in styles.findall(W + "style")}
        defaults = {s.get(W + "type"): key for key, s in by_id.items() if s.get(W + "default") == "1"}
        default_hidden = enabled(styles.find(".//" + W + "rPrDefault/" + W + "rPr/" + W + "vanish"), W + "val")

        def hidden_by_style(name):
            visited = set()
            while name in by_id and name not in visited:
                visited.add(name)
                style = by_id[name]
                vanish = style.find(W + "rPr/" + W + "vanish")
                if vanish is not None:
                    return enabled(vanish, W + "val")
                parent = style.find(W + "basedOn")
                name = parent.get(W + "val") if parent is not None else None
            return False

        def paragraph_text(source):
            pstyle = source.find(W + "pPr/" + W + "pStyle")
            hidden = default_hidden or hidden_by_style(
                pstyle.get(W + "val") if pstyle is not None else defaults.get("paragraph")
            )
            pieces = []

            def visit(node):
                if node.tag == W + "r":
                    props = node.find(W + "rPr")
                    style = node.find(W + "rPr/" + W + "rStyle")
                    if hidden or hidden_by_style(
                        style.get(W + "val") if style is not None else defaults.get("character")
                    ):
                        return
                    if props is not None and any(
                        enabled(props.find(W + t), W + "val") for t in ("vanish", "webHidden", "specVanish")
                    ):
                        return
                    for part in node:
                        if part.tag == W + "t":
                            pieces.append(part.text or "")
                        elif part.tag == W + "tab":
                            pieces.append("\t")
                        elif part.tag in (W + "br", W + "cr"):
                            pieces.append("\n")
                        elif part.tag == W + "noBreakHyphen":
                            pieces.append("‑")
                elif node.tag in wrappers or node.tag in (W + "p", W + "hyperlink", W + "fldSimple"):
                    for part in node:
                        visit(part)

            visit(source)
            return "".join(pieces)

        wrappers = {W + tag for tag in ("sdt", "sdtContent", "ins", "moveTo", "smartTag", "customXml")}

        def blocks(source, dest):
            for node in source:
                if node.tag in wrappers:
                    blocks(node, dest)
                elif node.tag == W + "p":
                    from docx.oxml import OxmlElement

                    para = OxmlElement("w:p")
                    dest.append(para)
                    self.paragraphs.append((Paragraph(para, self.output), add(paragraph_text(node))))
                elif node.tag in (W + "tbl", W + "tr", W + "tc", W + "tblGrid", W + "tcPr"):
                    child = ET.SubElement(dest, node.tag)
                    if node.tag == W + "tbl":
                        props = ET.SubElement(child, W + "tblPr")
                        borders = ET.SubElement(props, W + "tblBorders")
                        for side in ("top", "left", "bottom", "right", "insideH", "insideV"):
                            ET.SubElement(
                                borders, W + side, {W + "val": "single", W + "sz": "4", W + "color": "B8B8B8"}
                            )
                    blocks(node, child)
                elif node.tag == W + "gridCol":
                    ET.SubElement(dest, node.tag)
                elif node.tag == W + "gridSpan" and re.fullmatch(r"[1-9][0-9]{0,2}", node.get(W + "val", "")):
                    ET.SubElement(dest, node.tag, {W + "val": node.get(W + "val")})
                elif node.tag == W + "vMerge" and node.get(W + "val", "continue") in ("continue", "restart"):
                    ET.SubElement(dest, node.tag, {W + "val": node.get(W + "val", "continue")})

        source = package.xml(package.main).find(W + "body")
        if source is None:
            raise Unsupported(INVALID)
        body = self.output.element.body
        section = body.sectPr
        body.remove(section)
        blocks(source, body)
        body.append(section)
        structural = {W + tag for tag in ("p", "tbl", "tr", "tc", "gridSpan", "vMerge")}
        self.structure = [(node.tag, node.get(W + "val")) for node in body.iter() if node.tag in structural]

    def render(self, values):
        for para, idx in self.paragraphs:
            para.text = values[idx]
        return saved(self.output)


def string_value(node):
    # Phonetic runs are auxiliary annotations, not part of the displayed string.
    return "".join(t.text or "" for t in node.xpath("s:t | s:r/s:t", namespaces={"s": S[1:-1]}))


class Spreadsheet:
    def __init__(self, package, add):
        from openpyxl import Workbook
        from openpyxl.utils import column_index_from_string

        self.output = Workbook()
        self.output.remove(self.output.active)
        self.cells = []
        self.rows = []
        root = package.xml(package.main)
        refs = package.relations(package.main)
        strings = package.related(package.main, "sharedStrings")
        shared = [string_value(v) for v in package.xml(strings[0]).findall(S + "si")] if strings else []
        styles = package.related(package.main, "styles")
        formats = []
        if styles:
            from openpyxl.styles.numbers import BUILTIN_FORMATS, is_date_format

            sheet_styles = package.xml(styles[0])
            custom = {x.get("numFmtId"): x.get("formatCode", "") for x in sheet_styles.iter(S + "numFmt")}
            for x in sheet_styles.findall(S + "cellXfs/" + S + "xf"):
                fmt = x.get("numFmtId", "0")
                code = BUILTIN_FORMATS.get(int(fmt), custom.get(fmt, ""))
                # Discard custom literal strings in source formatting.
                formats.append("yyyy-mm-dd hh:mm:ss" if is_date_format(code) else None)
        epoch = root.find(S + "workbookPr")
        if epoch is not None and epoch.get("date1904") in ("1", "true"):
            from openpyxl.utils.datetime import MAC_EPOCH

            self.output.epoch = MAC_EPOCH
        for sheet in root.findall(S + "sheets/" + S + "sheet"):
            if sheet.get("state", "visible") != "visible":
                continue
            kind, target = refs[sheet.attrib[R + "id"]]
            if kind != "worksheet":
                continue
            dest = self.output.create_sheet(f"Sheet{len(self.output.worksheets) + 1}")
            self.rows.append((dest.title, []))
            source = package.section(target)
            hidden = bytearray(16385)
            for col in source.findall(S + "cols/" + S + "col"):
                if col.get("hidden") in ("1", "true"):
                    lo, hi = int(col.attrib["min"]), int(col.attrib["max"])
                    if not 1 <= lo <= hi <= 16384:
                        raise Unsupported(INVALID)
                    hidden[lo : hi + 1] = bytes([1]) * (hi - lo + 1)
            last_row = 0
            for row in source.findall(S + "sheetData/" + S + "row"):
                rownum = int(row.get("r", last_row + 1))
                if not last_row < rownum <= 1048576:
                    raise Unsupported(INVALID)
                last_row = rownum
                if row.get("hidden") in ("1", "true"):
                    continue
                last_col = 0
                start = len(self.cells)
                for c in row.findall(S + "c"):
                    addr = c.get("r")
                    if addr:
                        m = re.fullmatch(r"([A-Z]{1,3})([1-9][0-9]{0,6})", addr)
                        if not m or int(m[2]) != rownum:
                            raise Unsupported(INVALID)
                        colnum = column_index_from_string(m[1])
                    else:
                        colnum = last_col + 1
                    if not last_col < colnum <= 16384:
                        raise Unsupported(INVALID)
                    last_col = colnum
                    if hidden[colnum]:
                        continue
                    typ = c.get("t", "n")
                    v = c.find(S + "v")
                    val = v.text if v is not None else None
                    if c.find(S + "f") is not None and val is None:
                        raise Unsupported("公式没有已保存的计算结果。请在 Excel 中重新计算并保存，或粘贴为值。")
                    if typ == "inlineStr":
                        item = c.find(S + "is")
                        val = string_value(item) if item is not None else ""
                    elif val is None:
                        continue
                    elif typ == "s":
                        index = int(val)
                        if not 0 <= index < len(shared):
                            raise Unsupported(INVALID)
                        val = shared[index]
                    elif typ == "n" and not re.fullmatch(r"[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[Ee][+-]?\d+)?", val):
                        raise Unsupported(INVALID)
                    elif typ == "b":
                        if val not in ("0", "1"):
                            raise Unsupported(INVALID)
                    elif typ not in ("n", "str", "d", "e"):
                        raise Unsupported(INVALID)
                    index = int(c.get("s", "0"))
                    fmt = formats[index] if 0 <= index < len(formats) else None
                    self.cells.append((dest.cell(rownum, colnum), add(val, "\t"), typ, val, fmt))
                # The next row starts a new line in the detection and comparison text.
                if len(self.cells) > start:
                    self.rows[-1][1].append((rownum, start, len(self.cells)))
                    add("", "\n")
        if not self.output.worksheets:
            raise Unsupported("Office 文件没有可读取的正文或单元格。图片文字请先做 OCR。")

    def comparison(self, values):
        sections = []
        for sheet, rows in self.rows:
            lines = [sheet]
            for _, start, end in rows:
                lines.append(
                    "\t".join(f"{cell.coordinate}  {values[idx]}" for cell, idx, *_ in self.cells[start:end])
                )
            sections.append("\n".join(lines))
        return "\n\n".join(sections)

    def render(self, values):
        for cell, index, typ, original, fmt in self.cells:
            val = values[index]
            cell.value = val
            cell.data_type = typ if val == original and typ in ("n", "b", "e") else "s"
            if fmt and cell.data_type == "n":
                cell.number_format = fmt
        return saved(self.output)


class Presentation:
    def __init__(self, package, add):
        root = package.xml(package.main)
        refs = package.relations(package.main)
        self.slides = []
        for slide in root.findall(P + "sldIdLst/" + P + "sldId"):
            kind, target = refs[slide.attrib[R + "id"]]
            if kind != "slide":
                raise Unsupported(INVALID)
            src = package.section(target)
            if src.get("show") in ("0", "false"):
                continue
            indices = []
            tree = src.find(P + "cSld/" + P + "spTree")
            if tree is None:
                raise Unsupported(INVALID)

            def shapes(group):
                for shape in group:
                    if shape.tag not in (P + "grpSp", P + "sp", P + "graphicFrame"):
                        continue
                    props = shape.find("./*/" + P + "cNvPr")
                    if props is not None and props.get("hidden") in ("1", "true"):
                        continue
                    if shape.tag == P + "grpSp":
                        shapes(shape)
                        continue
                    paras = (
                        shape.findall(P + "txBody/" + A + "p")
                        if shape.tag == P + "sp"
                        else shape.findall(".//" + A + "tbl/" + A + "tr/" + A + "tc/" + A + "txBody/" + A + "p")
                    )
                    for para in paras:
                        parts = []
                        for run in para:
                            if run.tag == A + "br":
                                parts.append("\v")
                            elif run.tag in (A + "fld", A + "r"):
                                parts.append(run.findtext(A + "t", ""))
                        indices.append(add("".join(parts)))

            shapes(tree)
            self.slides.append(indices)

    def comparison(self, values):
        return "\n\n".join(
            "\n".join([f"Slide {n}", *(values[i] for i in indices)]) for n, indices in enumerate(self.slides, 1)
        )

    def render(self, values):
        from pptx import Presentation as Deck
        from pptx.enum.text import MSO_AUTO_SIZE
        from pptx.util import Inches, Pt

        deck = Deck()
        for indices in self.slides:
            slide = deck.slides.add_slide(deck.slide_layouts[6])
            if not indices:
                continue
            shape = slide.shapes.add_textbox(
                Inches(0.45), Inches(0.35), deck.slide_width - Inches(0.9), deck.slide_height - Inches(0.7)
            )
            frame = shape.text_frame
            frame.word_wrap = True
            frame.auto_size = MSO_AUTO_SIZE.TEXT_TO_FIT_SHAPE
            for n, idx in enumerate(indices):
                para = frame.add_paragraph() if n else frame.paragraphs[0]
                para.text = values[idx]
                para.font.size = Pt(20)
        return saved(deck)


def saved(document):
    stream = io.BytesIO()
    document.save(stream)
    return stream.getvalue()


def read_office(kind, data, add):
    try:
        if data.startswith(b"\xd0\xcf\x11\xe0"):
            raise Unsupported("Office 文件已加密或使用旧版格式。请另存为未加密的 DOCX、XLSX 或 PPTX。")
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            package = Package(archive, kind)
            return {"docx": Word, "xlsx": Spreadsheet, "pptx": Presentation}[kind](package, add)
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
