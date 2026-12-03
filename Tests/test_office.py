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
from documents import Document, Unsupported, read_snapshot
from worker import Review, publish


class OfficeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.files = fixtures()

    def test_review_clean_copy_preserves_structure_and_drops_ancillary_parts(self):
        for method in ("replace", "remove"):
            for ext, data in self.files.items():
                with self.subTest(method=method, ext=ext), tempfile.TemporaryDirectory() as tmp:
                    root = Path(tmp)
                    source = root / ("Brief." + ext.upper())
                    source.write_bytes(data)
                    original = hashlib.sha256(data).digest()
                    doc = Document(*read_snapshot(source))
                    self.assertNotIn("private-", doc.surface)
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
                    with ZipFile(copy) as archive:
                        for member in archive.namelist():
                            self.assertNotIn(b"private-", archive.read(member), member)
                            self.assertNotIn(b"casey@example.test", archive.read(member), member)
                    if ext == "docx":
                        self.assertEqual(Word(copy).tables[0].cell(0, 1).text, "Keep the blue cover.")
                    elif ext == "xlsx":
                        book = load_workbook(copy)
                        self.assertEqual(book.sheetnames, ["Sheet1", "Sheet2"])
                        self.assertEqual(book.active["D4"].value, "Budget approved.")
                        self.assertEqual(book.worksheets[1]["C3"].value, 24)
                    else:
                        slides = Presentation(copy).slides
                        self.assertEqual(len(slides), 2)
                        self.assertIn("Keep the agenda.", slides[0].shapes[0].text)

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
        with self.assertRaisesRegex(Unsupported, "公式"):
            Document("xlsx", raw)
        raw = rewrite(
            raw, "xl/worksheets/sheet1.xml", lambda v: v.replace(b"<f>40+2</f><v></v>", b"<f>40+2</f><v>42</v>")
        )
        doc = Document("xlsx", raw)
        output = doc.render([s.text for s in doc.slots])
        sheet = load_workbook(io.BytesIO(output)).active
        self.assertEqual(sheet["A1"].value, 42)
        self.assertEqual(sheet["C4"].data_type, "s")
        self.assertEqual(sheet["C4"].value, "=literal")
        self.assertEqual(sheet["A5"].value, datetime(2026, 1, 2))
        self.assertIs(sheet["B1"].value, False)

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
