import unittest
from pathlib import Path
from verify_reference_syntax import verify_text

ROOT = Path(__file__).resolve().parents[2]


class ReferenceSyntaxTest(unittest.TestCase):
    def test_actual_references(self):
        paths = sorted((ROOT / "docs/references").glob("*.pine"))
        self.assertTrue(paths)
        for path in paths:
            with self.subTest(path=path.name):
                verify_text(path.read_text(encoding="utf-8"), path.name)

    def test_missing_two_reported_closing_parentheses(self):
        source = (ROOT / "docs/references/ahv10_capture.pine").read_text(encoding="utf-8")
        for name in ("zoneTop", "curStop"):
            good = f'str.tostring({name}, "#.################")'
            self.assertEqual(source.count(good), 1)
            with self.subTest(name=name):
                with self.assertRaisesRegex(ValueError, "unclosed"):
                    verify_text(source.replace(good, good[:-1]))
            source = source.replace(good, good[:-1])
        with self.assertRaisesRegex(ValueError, "unclosed"):
            verify_text(source)

    def test_delimiters_and_quotes(self):
        for source in ['x = ([)]', 'x = close[1', 'x = "missing', "x = 'missing", "x = 1)"]:
            with self.subTest(source=source):
                with self.assertRaises(ValueError):
                    verify_text(source)

    def test_unicode_only_in_strings_or_comments(self):
        verify_text('x = "عربي [ ( \\" // " // تعليق ) ]\ny = 1')
        for source in ['س = 1', 'x = ١', 'x = “translated”', 'x = 1\u200b']:
            with self.subTest(source=source):
                with self.assertRaisesRegex(ValueError, "invalid code character"):
                    verify_text(source)

    def test_scope(self):
        for name in ['plot', 'plotshape', 'fill', 'bgcolor', 'table.new', 'table.cell', 'hline']:
            with self.subTest(name=name):
                verify_text(f'{name}(1)')
                with self.assertRaisesRegex(ValueError, "outside global scope"):
                    verify_text(f'if true\n    {name}(1)')
        verify_text('if true\n    log.info("plot(close)") // table.cell(x)')


if __name__ == "__main__":
    unittest.main()
