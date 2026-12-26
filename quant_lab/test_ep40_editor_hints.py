"""Flutter signature hints must remain a projection of the local parser."""
from pathlib import Path
import re
import unittest
from pine_frontend import TA_NAMED_SIGNATURES


class EditorHints(unittest.TestCase):
    def test_local_signatures_match_every_required_and_optional_parameter(self):
        source = (Path(__file__).resolve().parents[1] /
                  'flutter_app/lib/pine_runtime/pine_code_editor.dart')
        hints = source.read_text(encoding='utf8').split(
            'static const _technicalCalls = <String, String>{', 1)[1].split('};', 1)[0]
        rows = re.findall(r"'(ta\.[a-z_]+)': '([^']+)'", hints)
        self.assertEqual(len(rows), len(TA_NAMED_SIGNATURES))
        for name, (parameters, minimum) in TA_NAMED_SIGNATURES.items():
            labels = [field if i < minimum else f'[{field}]'
                      for i, field in enumerate(parameters)]
            self.assertEqual(dict(rows).get(name), f"{name}({', '.join(labels)})")
