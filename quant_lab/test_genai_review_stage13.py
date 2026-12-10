from importlib.metadata import version, PackageNotFoundError
import json
import unittest

from quant_lab.genai_review_stage13 import parse_local_review, structured_config, typed_sdk_config

PIN = "a" * 64
NOTE = dict(evidence_sha256=PIN, label="needs_review", summary="Forecast path coverage is limited.")


class ReviewContractTest(unittest.TestCase):
    def test_parse_advisory_only(self):
        r = parse_local_review(json.dumps(NOTE).encode(), expected_sha256=PIN)
        self.assertEqual(r.summary, NOTE["summary"])
        self.assertFalse(hasattr(r, "approved"))

    def test_refuses_duplicates_and_permissions(self):
        values = [dict(NOTE, execute=True), dict(NOTE, label="approved"),
                  dict(NOTE, summary=["text"]), dict(NOTE, summary="\ud800")]
        for row in values:
            with self.assertRaises(ValueError):
                parse_local_review(json.dumps(row).encode(), expected_sha256=PIN)
        bad = json.dumps(NOTE).encode()[:-1] + b',"label":"needs_review"}'
        with self.assertRaisesRegex(ValueError, "duplicate"):
            parse_local_review(bad, expected_sha256=PIN)

    def test_refuses_oversize_and_wrong_evidence(self):
        with self.assertRaisesRegex(ValueError, "length"):
            parse_local_review(b"a" * 4097, expected_sha256=PIN)
        with self.assertRaisesRegex(ValueError, "unmatched"):
            parse_local_review(json.dumps(NOTE).encode(), expected_sha256="b"*64)

    def test_schema_is_narrow_and_returned_fresh(self):
        schema = structured_config()
        self.assertFalse(schema["response_json_schema"]["additionalProperties"])
        schema["response_json_schema"]["required"].clear()
        self.assertEqual(len(structured_config()["response_json_schema"]["required"]), 3)

    def test_optional_actual_sdk_local_only(self):
        try:
            version("google-genai")
        except PackageNotFoundError:
            self.skipTest("google-genai is not installed")
        config = typed_sdk_config()
        self.assertEqual(config.response_mime_type, "application/json")
        self.assertFalse(config.response_json_schema["additionalProperties"])
        self.assertIsNone(config.tools)
