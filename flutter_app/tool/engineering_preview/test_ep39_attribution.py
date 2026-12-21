from io import BytesIO
from zipfile import ZipFile
import unittest
import ep39_attribution as a


class SourceTests(unittest.TestCase):
    def test_coordinates(self):
        self.assertEqual(a.reference("androidx.core:core:1.17.0"),
                         a.GOOGLE+"androidx/core/core/1.17.0/core-1.17.0")
        self.assertTrue(a.reference("io.flutter:test:1").startswith(a.ENGINE))
        self.assertTrue(a.reference("com.google:gson:2").startswith(a.CENTRAL))

    def test_exact_header_and_notice(self):
        f = BytesIO()
        with ZipFile(f, "w") as z:
            z.writestr("A.kt", "// Copyright 2022 Example\nclass A")
            z.writestr("META-INF/NOTICE", "a\nb")
        rec = a.source_info(f.getvalue())
        self.assertEqual(rec["copyrights"], ["Copyright 2022 Example"])
        self.assertEqual(rec["source_texts"], {"META-INF/NOTICE": "a\nb"})
        self.assertRaises(Exception, a.source_info, b"not a jar")
