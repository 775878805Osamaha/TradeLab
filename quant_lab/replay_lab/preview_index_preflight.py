"""Metadata-only diagnostics; never opens a store or admits a route.

Preview wire/backend controls remain authoritative, as do owner approval,
authenticated manifests/records and provenance checks in the Replay engine.
"""
from dataclasses import dataclass

PREVIEW_ROWS = 4096
PREVIEW_TARGETS_PER_REQUEST = 16
PREVIEW_SEGMENT_SPAN = 172


@dataclass(frozen=True, slots=True)
class PreviewIndexMetadata:
    closed_rows: int
    supplemental_feeds: bool
    segment_span: int
    requested_preparation_targets: int | None = None


def preview_index_preflight(meta: PreviewIndexMetadata) -> tuple[str, ...]:
    """Return blockers detectable from declared metadata; () grants no access."""
    if (type(meta) is not PreviewIndexMetadata
            or type(meta.closed_rows) is not int or meta.closed_rows < 1
            or type(meta.supplemental_feeds) is not bool
            or type(meta.segment_span) is not int or meta.segment_span < 1
            or (meta.requested_preparation_targets is not None
                and (type(meta.requested_preparation_targets) is not int
                     or meta.requested_preparation_targets < 1))):
        raise ValueError("invalid Replay preflight metadata")
    blockers = []
    if meta.closed_rows > PREVIEW_ROWS:
        blockers.append("PREVIEW_ROW_BOUND")
    if meta.supplemental_feeds:
        blockers.append("PREVIEW_UI_SUPPLEMENTAL_FEEDS_UNSUPPORTED")
    if meta.segment_span != PREVIEW_SEGMENT_SPAN:
        blockers.append("PREVIEW_PACK_LAYOUT_MISMATCH")
    # This is a per-request guard, not a claim about the existing audit count.
    targets = meta.requested_preparation_targets
    if targets is not None and targets > PREVIEW_TARGETS_PER_REQUEST:
        blockers.append("PREVIEW_PREPARATION_REQUEST_BOUND")
    return tuple(blockers)
