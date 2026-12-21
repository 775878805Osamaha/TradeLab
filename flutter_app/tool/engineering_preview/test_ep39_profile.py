from pathlib import Path
import tempfile
import unittest

from ep39_profile import audit, inventory, product_manifest

PROFILE = """profileRuntimeClasspath - Runtime
+--- project :app_links
+--- project :flutter_secure_storage
+--- project :sqflite_android
+--- io.flutter:arm64_v8a_profile:1.0.0
|    +--- com.google.guava:listenablefuture:1.0 -> 9999.0-empty-to-avoid-conflict-with-guava
A web-based, searchable dependency report is available
"""


class ProfileTest(unittest.TestCase):
    def test_stage(self):
        source = (Path(__file__).resolve().parents[2] / "pubspec.yaml").read_text()
        result = product_manifest(source)
        self.assertEqual(result.split("dev_dependencies:")[0].strip().split("\nflutter:\n")[0].strip(),
                         source.split("dev_dependencies:")[0].strip())
        self.assertEqual(result.split("\nflutter:\n")[1], source.split("\nflutter:\n")[1])
        self.assertNotIn("integration_test", result)
        self.assertNotIn("dev_dependencies:", result)
        for invalid in (result, source + source, source.replace("  flutter_test:", "overrides:"),
                        source.replace("  http:", "  integration_test:")):
            with self.assertRaises(ValueError):
                product_manifest(invalid)

    def test_graph(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "bom.json"
            audit(PROFILE, "packages:\n", out)
            self.assertIn("9999.0-empty", out.read_text())
            for extra in ("project :integration_test", "com.google.guava:guava:28.1-android (*)",
                          "androidx.test:runner:1.3.0", "junit:junit:4.12", "bad", "a:b:1 FAILED"):
                with self.assertRaises(ValueError):
                    audit(PROFILE.replace("A web", "|    +--- " + extra + "\nA web"), "", out)
            with self.assertRaises(ValueError):
                audit(PROFILE, "packages:\n  integration_test:\n", out)
            with self.assertRaises(ValueError):
                inventory(PROFILE.split("A web")[0])

    def test_advisory_coverage(self):
        from ep39_advisories import scan
        packages = [("Maven", "junit:junit", "4.12"), ("Pub", "http", "1.0.0")]
        for malformed in ([], [{}], [{}, {"next_page_token": "more"}], [{"error": "x"}, {}]):
            with self.assertRaises(ValueError):
                scan(packages, lambda _: malformed)
        result = scan(packages, lambda _: [{"vulns": [{"id": "fixture"}]}, {}])
        self.assertEqual([row["ids"] for row in result], [["fixture"], []])
