import io
import unittest
import warnings
import zipfile
from ep39_payload import inventory


class PayloadTests(unittest.TestCase):
    def archive(self, *paths, data=b"pass"):
        blob = io.BytesIO()
        with zipfile.ZipFile(blob, "w") as z:
            for p in paths:
                z.writestr(p, data)
        return blob

    def test_excluded(self):
        for path in ("modules/orjson/__init__.py", "modules/VectorBT.py",
                     "modules/nautilus_trader/__init__.py", "modules/nautilus-trader-1.dist-info/LICENSE",
                     "python/lib/ensurepip/__init__.py", "modules/PIP/__init__.py",
                     "modules/freqtrade-1.dist-info/METADATA",
                     "python/lib/site-packages/not_allowed.py", "modules/a.whl"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                inventory(self.archive(path))

    def test_path_and_duplicates(self):
        for p in ("modules/../x", "/modules/x", "modules//x", "modules/./x"):
            with self.subTest(path=p), self.assertRaises(ValueError):
                inventory(self.archive(p))
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", UserWarning)
            with self.assertRaises(ValueError):
                inventory(self.archive("modules/x", "modules/x"))

    def test_disguised_containers(self):
        for data in (self.archive("modules/x.py").getvalue(), b"\x7fELF" + bytes(64)):
            with self.assertRaises(ValueError):
                inventory(self.archive("modules/a.dat", data=data))

    def test_crc(self):
        bad = self.archive("modules/check.py").getvalue().replace(b"pass", b"fail")
        with self.assertRaises(ValueError):
            inventory(io.BytesIO(bad))

    def test_machine_and_inventory(self):
        name = "python/lib/x.so"
        with self.assertRaises(ValueError):
            inventory(self.archive(name))
        elf = bytearray(64)
        elf[:6] = bytes([127, 69, 76, 70, 2, 1])
        elf[18] = 183
        entry = inventory(self.archive(name, data=bytes(elf)))
        self.assertEqual(len(entry["extension_sha256"][name]), 64)
        self.assertTrue(entry["runtime_crc_verified"])
        self.assertEqual(entry["inspected_member_count"], 1)
