"""Local contract for optional research notes. No client, credentials, or transport."""
from dataclasses import dataclass
import json
import re

LABELS = ("limitations", "needs_review", "not_enough_evidence")
FIELDS = ("evidence_sha256", "label", "summary")
MAX_BYTES = 4096


def structured_config():
    """Dictionary accepted by Google Gen AI's typed GenerateContentConfig."""
    return {
        "response_mime_type": "application/json",
        "response_json_schema": {
            "type": "object", "required": list(FIELDS), "additionalProperties": False,
            "properties": {"evidence_sha256": {"type": "string"},
                           "label": {"type": "string", "enum": list(LABELS)},
                           "summary": {"type": "string"}},
        },
    }


def typed_sdk_config():
    """Optional local schema construction; no SDK client is built."""
    from google.genai.types import GenerateContentConfig
    return GenerateContentConfig(**structured_config())


@dataclass(frozen=True)
class AdvisoryReview:
    evidence_sha256: str
    label: str
    summary: str


def _unique(pairs):
    d = {}
    for k, value in pairs:
        if k in d:
            raise ValueError("duplicate JSON member")
        d[k] = value
    return d


def parse_local_review(body, *, expected_sha256):
    """Untrusted text is a note only; it cannot signal approval or execution."""
    is_sha = lambda x: type(x) is str and re.fullmatch("[0-9a-f]{64}", x) is not None
    if not is_sha(expected_sha256) or type(body) is not bytes or not 0 < len(body) <= MAX_BYTES:
        raise ValueError("invalid evidence digest or review payload length")
    try:
        row = json.loads(body.decode("utf-8"), object_pairs_hook=_unique)
    except (UnicodeError, RecursionError) as e:
        raise ValueError("invalid review encoding or nesting") from e
    if type(row) is not dict or set(row) != set(FIELDS):
        raise ValueError("unexpected review fields")
    if (not is_sha(row["evidence_sha256"]) or row["evidence_sha256"] != expected_sha256
            or type(row["label"]) is not str or row["label"] not in LABELS):
        raise ValueError("unmatched evidence or unsupported advisory label")
    summary = row["summary"]
    if (type(summary) is not str or not summary.strip() or len(summary) > 800
            or any(ord(ch) < 32 or 0xD800 <= ord(ch) <= 0xDFFF for ch in summary)):
        raise ValueError("invalid advisory text")
    return AdvisoryReview(row["evidence_sha256"], row["label"], summary)
