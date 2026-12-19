import unittest

from .preview_index_preflight import PreviewIndexMetadata, preview_index_preflight
from .termux_private_replay import EXPECTED, LIMIT_PACKS, ROWS


class PreviewIndexPreflightTests(unittest.TestCase):
    def test_full_lab_scope_is_not_the_embedded_preview(self):
        self.assertEqual((ROWS, len(EXPECTED)), (11481, 638))
        full_span = (ROWS + LIMIT_PACKS - 1) // LIMIT_PACKS
        self.assertEqual(full_span, 479)
        self.assertEqual(
            preview_index_preflight(PreviewIndexMetadata(ROWS, True, full_span, len(EXPECTED))),
            ("PREVIEW_ROW_BOUND", "PREVIEW_UI_SUPPLEMENTAL_FEEDS_UNSUPPORTED",
             "PREVIEW_PACK_LAYOUT_MISMATCH", "PREVIEW_PREPARATION_REQUEST_BOUND"),
        )

    def test_preview_metadata_can_fit_without_asserting_authority(self):
        self.assertEqual(preview_index_preflight(PreviewIndexMetadata(4096, False, 172, 16)), ())
        self.assertEqual(preview_index_preflight(PreviewIndexMetadata(4096, False, 172)), ())
        self.assertEqual(preview_index_preflight(PreviewIndexMetadata(4096, False, 172, 17)),
                         ("PREVIEW_PREPARATION_REQUEST_BOUND",))

    def test_untyped_and_invalid_counts_are_rejected(self):
        for invalid in (
            PreviewIndexMetadata(True, False, 172),
            PreviewIndexMetadata(4096, 0, 172),
            PreviewIndexMetadata(4096, False, False),
            PreviewIndexMetadata(4096, False, 172, 0),
            PreviewIndexMetadata(4096, False, 172, True),
            {"closed_rows": 4096},
        ):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                preview_index_preflight(invalid)
