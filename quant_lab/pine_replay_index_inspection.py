"""Host-only authenticated discovery and audit of existing segmented Replay packs.

Isolated from the files that define checkpoint provenance: inspection does
not alter runtime execution, serialization, or trust at seek time.
"""
from decimal import DecimalException

from pine_frontend import PineError
from pine_replay_checkpoint import restore
from pine_replay_checkpoint_codec import CheckpointCancelled, check_cancelled
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_session import ReplayCancelled, _fork_engine


def _discover(session, through, cancelled):
    if (not isinstance(session._durable, ReplayCheckpointSegmentStore)
            or type(through) is not int or not 0 <= through <= session.length):
        raise PineError("authenticated Replay index requires a valid packed-store prefix")
    check_cancelled(cancelled)
    if not through:
        return None, ()
    route = session._provenance_digest(cancelled)
    return route, session._durable.candidates(route, through, cancelled=cancelled)


def inspect_index(session, *, authorized_through, cancelled=None):
    """Return a signed directory count for the trusted prefix, not checkpoint state."""
    try:
        _, cursors = _discover(session, authorized_through, cancelled)
        return len(cursors)
    except CheckpointCancelled as exc:
        raise ReplayCancelled("Replay index discovery cancelled") from exc


def verify_index(session, *, authorized_through, cancelled=None, progress=None):
    """Explicit read-only deep audit in a trusted host worker.

    Each candidate is authenticated and restored independently using the
    same checks as a seek. No audit output is ever used as trust evidence
    by a subsequent seek, and no session state is advanced or published.
    """
    rejected = 0
    try:
        route, cursors = _discover(session, authorized_through, cancelled)
        for checked, cursor in enumerate(reversed(cursors), 1):
            try:
                doc = session._durable.get(route, cursor, cancelled=cancelled)
                seeds = tuple((key, _fork_engine(engine)) for key, engine in session._seed)
                restore(doc, cursor, seeds, session._bars[cursor - 1],
                        context=session._request_context, cancelled=cancelled)
            except CheckpointCancelled:
                raise
            except (OSError, ValueError, TypeError, AttributeError, RecursionError, DecimalException):
                rejected += 1
            if progress is not None:
                progress(checked, len(cursors), rejected)
        check_cancelled(cancelled)
    except CheckpointCancelled as exc:
        raise ReplayCancelled("Replay index verification cancelled") from exc
    return len(cursors), rejected
