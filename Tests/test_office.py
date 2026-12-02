import hashlib
import io
import tempfile
import unittest
from pathlib import Path
from zipfile import ZipFile

from docx import Document as Word
from openpyxl import Workbook, load_workbook
from pptx import Presentation

from office_fixtures import fixtures, rewrite, saved
from test_engine import NoSpans
from documents import Document, Problem, Unsupported, read_snapshot
from worker import Review, publish


class OfficeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = fixtures()

    def test_redaction_preserves_layout_and_embedded_images(self):
        for method in ("replace", "remove"):
            for ext, data in self.files.items():
                with self.subTest(method=method, ext=ext), tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    source = root / ("Brief." + ext.upper())
                    source.write_bytes(data)
                    original = hashlib.sha256(data).digest()
                    doc = Document(*read_snapshot(source))
                    self.assertIn("casey@example.test", doc.surface)
                    diff = []
                    (out,) = publish(
                        [Review(doc, NoSpans(), source.name)], {"email"}, method, root / "out", comparisons=diff
                    )
                    copy = Path(out)
                    self.assertEqual(copy.name, "Brief（脱敏版）." + ext.upper())
                    self.assertEqual(hashlib.sha256(source.read_bytes()).digest(), original)
                    self.assertEqual(
                        diff[0]["after"],
                        diff[0]["before"].replace(
                            "casey@example.test", "[EMAIL_1]" if method == "replace" else ""
                        ),
                    )
                    with ZipFile(io.BytesIO(data)) as src, ZipFile(copy) as archive:
                        images = [n for n in src.namelist() if "/media/" in n]
                        self.assertTrue(images)
                        for n in images:
                            self.assertEqual(src.read(n), archive.read(n))
                        self.assertFalse(any(n.startswith("docProps/") for n in archive.namelist()))
                        for member in archive.namelist():
                            self.assertNotIn(b"private-revision-token", archive.read(member), member)
                            self.assertNotIn(b"casey@example.test", archive.read(member), member)
                    if ext == "docx":
                        docx = Word(copy)
                        self.assertEqual(len(docx.inline_shapes), 1)
                        self.assertEqual(docx.sections[0].header.paragraphs[0].text, "private-header-token")
                        runs = docx.paragraphs[1].runs
                        self.assertEqual(runs[0].text, "Contact: ")
                        bold = next(run for run in runs if run.bold)
                        self.assertEqual(bold.text, "[EMAIL_1]" if method == "replace" else "")
                        self.assertEqual(Word(copy).tables[0].cell(0, 1).text, "Keep the blue cover.")
                    elif ext == "xlsx":
                        book = load_workbook(copy)
                        self.assertEqual(book.sheetnames, ["private-tab-token", "private-sheet-token", "Next"])
                        self.assertEqual(book.worksheets[1].sheet_state, "veryHidden")
                        self.assertEqual(book.active["H3"].value, "=1+2")
                        self.assertEqual(book.active.column_dimensions["D"].width, 30)
                        self.assertIn("F2:G2", book.active.merged_cells)
                        self.assertEqual(book.active["D4"].value, "Budget approved.")
                        self.assertEqual(book.worksheets[-1]["C3"].value, 24)
                    else:
                        slides = Presentation(copy).slides
                        self.assertEqual(len(slides), 3)
                        self.assertEqual(slides[1]._element.get("show"), "0")
                        self.assertEqual(slides[0].shapes[1].table.cell(0, 0).text, "Keep the agenda.")
                        self.assertEqual(
                            slides[0].shapes[0].left, Presentation(io.BytesIO(data)).slides[0].shapes[0].left
                        )
                        self.assertEqual(tuple(slides[0].shapes[3].chart.series[0].values), (18, 24))

    def test_excel_cached_formula_dates_numbers_and_literal_text(self):
        from datetime import datetime

        book = Workbook()
        sheet = book.active
        sheet["A1"] = "=40+2"
        sheet["C4"] = "=literal"
        sheet["C4"].data_type = "s"
        sheet["A5"] = datetime(2026, 1, 2)
        sheet["B1"] = False
        raw = saved(book)
        self.assertIsNotNone(Document("xlsx", raw))
        raw = rewrite(
            raw, "xl/worksheets/sheet1.xml", lambda v: v.replace(b"<f>40+2</f><v></v>", b"<f>40+2</f><v>42</v>")
        )
        doc = Document("xlsx", raw)
        output = doc.render([s.text for s in doc.slots])
        sheet = load_workbook(io.BytesIO(output)).active
        self.assertEqual(sheet["A1"].value, "=40+2")
        self.assertEqual(load_workbook(io.BytesIO(output), data_only=True).active["A1"].value, 42)
        self.assertEqual(sheet["C4"].data_type, "s")
        self.assertEqual(sheet["C4"].value, "=literal")
        self.assertEqual(sheet["A5"].value, datetime(2026, 1, 2))
        self.assertIs(sheet["B1"].value, False)

    def test_chart_and_embedded_workbook_redact_the_same_label(self):
        from pptx.chart.data import CategoryChartData
        from pptx.enum.chart import XL_CHART_TYPE
        from pptx.util import Inches

        deck = Presentation()
        slide = deck.slides.add_slide(deck.slide_layouts[6])
        data = CategoryChartData()
        data.categories = ["casey@example.test", "Q2"]
        data.add_series("Revenue", (18, 24))
        slide.shapes.add_chart(XL_CHART_TYPE.COLUMN_CLUSTERED, Inches(1), Inches(2), Inches(5), Inches(3), data)
        slide.notes_slide.notes_text_frame.text = "Contact casey@example.test"
        with tempfile.TemporaryDirectory() as tmp:
            (path,) = publish(
                [Review(Document("pptx", saved(deck)), NoSpans(), "sales.pptx")], {"email"}, "replace", Path(tmp)
            )
            slide = Presentation(path).slides[0]
            chart = slide.shapes[0].chart
            self.assertEqual(tuple(chart.series[0].values), (18, 24))
            self.assertEqual([str(label) for label in chart.plots[0].categories], ["[EMAIL_1]", "Q2"])
            self.assertIn("[EMAIL_1]", slide.notes_slide.notes_text_frame.text)
            with ZipFile(path) as archive:
                embedded = next(n for n in archive.namelist() if n.endswith(".xlsx"))
                book = load_workbook(io.BytesIO(archive.read(embedded)))
                self.assertEqual(book.active["A2"].value, "[EMAIL_1]")

    def test_shared_rich_strings_and_hidden_cells(self):
        import xlsxwriter

        source = io.BytesIO()
        with xlsxwriter.Workbook(source, {"in_memory": True}) as workbook:
            sheet = workbook.add_worksheet("Contacts")
            bold = workbook.add_format({"bold": True})
            for row in (0, 2):
                sheet.write_rich_string(row, 0, "Email: ", bold, "casey@", "example.test")
            sheet.set_row(2, None, None, {"hidden": True})
        with tempfile.TemporaryDirectory() as tmp:
            (path,) = publish(
                [Review(Document("xlsx", source.getvalue()), NoSpans(), "contacts.xlsx")],
                {"email"},
                "replace",
                Path(tmp),
            )
            sheet = load_workbook(path).active
            self.assertEqual(sheet["A1"].value, "Email: [EMAIL_1]")
            self.assertEqual(sheet["A3"].value, sheet["A1"].value)
            self.assertTrue(sheet.row_dimensions[3].hidden)
            with ZipFile(path) as archive:
                self.assertIn(b"<b", archive.read("xl/sharedStrings.xml"))

    def test_referenced_private_sheet_name_stops_export(self):
        book = Workbook()
        book.active.title = "casey@example.test"
        book.active["A1"] = 18
        book.create_sheet("Report")["A1"] = "='casey@example.test'!A1"
        with tempfile.TemporaryDirectory() as tmp:
            review = Review(Document("xlsx", saved(book)), NoSpans(), "ref.xlsx")
            with self.assertRaisesRegex(Problem, "引用"):
                publish([review], {"email"}, "replace", Path(tmp))
            self.assertEqual(list(Path(tmp).iterdir()), [])

    def test_refuses_unreadable_office_inputs(self):
        invalid = [
            ("docx", b"renamed text"),
            ("docx", self.files["xlsx"]),
            ("pptx", b"\xd0\xcf\x11\xe0compound"),
            ("docx", saved(Word())),
            (
                "docx",
                rewrite(
                    self.files["docx"],
                    "[Content_Types].xml",
                    lambda v: v.replace(
                        b"wordprocessingml.document.main+xml", b"ms-word.document.macroEnabled.main+xml"
                    ),
                ),
            ),
            (
                "docx",
                rewrite(
                    self.files["docx"],
                    "word/document.xml",
                    lambda v: v.replace(b"<w:document ", b"<!DOCTYPE test><w:document ", 1),
                ),
            ),
        ]
        for ext, data in invalid:
            with self.subTest(ext=ext), self.assertRaises(Unsupported):
                Document(ext, data)

    def test_blank_after_full_removal_verifies(self):
        word = Word()
        word.add_paragraph("casey@example.test")
        with tempfile.TemporaryDirectory() as tmp:
            (file,) = publish(
                [Review(Document("docx", saved(word)), NoSpans(), "wash.docx")], {"email"}, "remove", Path(tmp)
            )
            self.assertEqual(Word(file).paragraphs[0].text, "")
