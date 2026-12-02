"""Synthetic Office packages with separate visible and private ancillary content."""

from io import BytesIO
from zipfile import ZipFile

from PIL import Image
from docx import Document
from docx.oxml import OxmlElement
from openpyxl import Workbook
from openpyxl.comments import Comment
from openpyxl.drawing.image import Image as ExcelImage
from pptx.chart.data import CategoryChartData
from pptx.enum.chart import XL_CHART_TYPE
from pptx import Presentation
from pptx.util import Inches


def saved(doc):
    out = BytesIO()
    doc.save(out)
    return out.getvalue()


def rewrite(data, member, update):
    out = BytesIO()
    with ZipFile(BytesIO(data)) as src, ZipFile(out, "w") as dst:
        for name in src.namelist():
            raw = src.read(name)
            dst.writestr(name, update(raw) if name == member else raw)
    return out.getvalue()


def fixtures():
    picture = BytesIO()
    Image.new("RGB", (32, 16), "#236981").save(picture, "PNG")
    png = picture.getvalue()
    word = Document()
    word.add_picture(BytesIO(png))
    p = word.add_paragraph("Contact: ")
    p.add_run("casey@").bold = True
    p.add_run("example.test")
    word.add_table(rows=1, cols=2).cell(0, 1).text = "Keep the blue cover."
    word.sections[0].header.paragraphs[0].text = "private-header-token"
    word.core_properties.author = "private-author-token"
    p.add_run("private-hidden-token").font.hidden = True
    deleted = OxmlElement("w:del")
    deleted.append(p.add_run("private-revision-token")._r)
    p._p.append(deleted)
    word.add_comment(p.runs[0], "private-comment-token", "Reviewer")

    book = Workbook()
    sheet = book.active
    sheet.add_image(ExcelImage(BytesIO(png)), "D8")
    sheet.column_dimensions["D"].width = 30
    sheet.merge_cells("F2:G2")
    sheet["H3"] = "=1+2"
    sheet.title = "private-tab-token"
    sheet["A1"] = "casey@example.test"
    sheet["D4"] = "Budget approved."
    sheet["A1"].comment = Comment("private-comment-token", "Reviewer")
    sheet["A1"].hyperlink = "https://example.test/private-link-token"
    sheet["B2"] = "private-row-token"
    sheet.row_dimensions[2].hidden = True
    sheet["C1"] = "private-column-token"
    sheet.column_dimensions["C"].hidden = True
    book.create_sheet("private-sheet-token")["B5"] = "private-hidden-token"
    book.worksheets[-1].sheet_state = "veryHidden"
    book.create_sheet("Next")["C3"] = 24

    deck = Presentation()
    slide = deck.slides.add_slide(deck.slide_layouts[6])
    box = slide.shapes.add_textbox(Inches(0.5), Inches(0.5), Inches(7), Inches(1))
    p = box.text_frame.paragraphs[0]
    p.add_run().text = "casey@"
    p.add_run().text = "example.test"
    slide.shapes.add_table(1, 1, 0, Inches(2), Inches(4), Inches(0.4)).table.cell(0, 0).text = "Keep the agenda."
    slide.shapes.add_picture(BytesIO(png), Inches(5), Inches(1))
    chart = CategoryChartData()
    chart.categories = ["Q1", "Q2"]
    chart.add_series("Revenue", (18, 24))
    slide.shapes.add_chart(XL_CHART_TYPE.COLUMN_CLUSTERED, Inches(.5), Inches(3), Inches(6), Inches(3), chart)
    slide.notes_slide.notes_text_frame.text = "private-notes-token"
    hidden = deck.slides.add_slide(deck.slide_layouts[1])
    hidden._element.set("show", "0")
    hidden.shapes.title.text = "private-slide-token"
    deck.slides.add_slide(deck.slide_layouts[6])
    return {"docx": saved(word), "xlsx": saved(book), "pptx": saved(deck)}
