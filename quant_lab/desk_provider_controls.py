"""Owner-local app provider policy projection; never configures or calls a model."""

from research_model_adapters import _ENDPOINTS, configured_provider_status


def provider_status():
    """Expose capabilities without reading owner credentials or contacting hosts."""
    return {
        "schema": "tradelab.quant.provider-policy.v1",
        "providers": {
            kind: configured_provider_status(
                kind, "inspection-only", authorized_remote=False, env={}
            )
            for kind in sorted(_ENDPOINTS)
        },
        "inference_allowed": False,
        "credential_inputs_allowed": False,
        "request_token_limit": 0,
    }

# A label in the local plan is never a permission. Limit model assignment to
# advisory roles; deterministic risk, orders and evidence cannot be routed.
DRAFT_ROLES = ("SCOUT", "SHILL")
DRAFT_TOKENS = (0, 128, 256, 512)
_DRAFT_SCHEMA = "tradelab.quant.local-provider-draft.v1"


def _valid_draft(model, role, planned_tokens):
    from research_model_adapters import _MODEL

    return (type(model) is str and _MODEL.fullmatch(model) is not None
            and role in DRAFT_ROLES and type(planned_tokens) is int
            and planned_tokens in DRAFT_TOKENS)


def validate_draft(change):
    """Validate every caller field before an optional loopback observation."""
    if (type(change) is not dict
            or set(change) != {"provider", "model", "role", "planned_tokens", "revision"}
            or change["provider"] != "ollama"
            or type(change["revision"]) is not int
            or not 0 <= change["revision"] < 2**31 - 1
            or not _valid_draft(change["model"], change["role"], change["planned_tokens"])):
        raise ValueError("invalid provider draft")


def provider_draft(queue, change=None):
    """Durable local configuration only. No code executing a route reads it."""
    if change is not None:
        validate_draft(change)
    with queue._transaction() as db:
        db.execute("""CREATE TABLE IF NOT EXISTS desk_provider_draft_v1 (
            slot INTEGER PRIMARY KEY CHECK(slot = 1),
            model TEXT NOT NULL, role TEXT NOT NULL, planned_tokens INTEGER NOT NULL,
            revision INTEGER NOT NULL CHECK(revision > 0))""")
        row = db.execute(
            "SELECT model, role, planned_tokens, revision FROM desk_provider_draft_v1 WHERE slot=1"
        ).fetchone()
        if row is not None:
            model, role, tokens, revision = tuple(row)
            if (not _valid_draft(model, role, tokens)
                    or type(revision) is not int or not 1 <= revision < 2**31):
                raise ValueError("invalid stored provider draft")
        else:
            model, role, tokens, revision = None, None, 0, 0
        if change is not None:
            if change["revision"] != revision:
                raise ValueError("stale provider draft")
            model, role, tokens = change["model"], change["role"], change["planned_tokens"]
            revision += 1
            db.execute("""INSERT INTO desk_provider_draft_v1 VALUES(1,?,?,?,?)
                ON CONFLICT(slot) DO UPDATE SET model=excluded.model, role=excluded.role,
                planned_tokens=excluded.planned_tokens, revision=excluded.revision""",
                       (model, role, tokens, revision))
    return {"schema": _DRAFT_SCHEMA, "provider": "ollama", "model": model,
            "role": role, "planned_tokens": tokens, "revision": revision,
            "inference_allowed": False, "request_token_limit": 0}
