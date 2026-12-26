"""Owner-local Phase 1 projection, not an authority or runtime registry."""
from access_policy import READ_GRANTS, READ_SCOPES, ROLE_NAMES

_ROLES = (
    "chief_of_staff", "market_scout", "strategy_researcher",
    "independent_validator", "portfolio_manager", "risk_officer",
    "execution_trader",
)
_JOB_STATES = frozenset(("queued", "running", "completed", "failed", "stopped"))


def project(queue, *, seed_job_id=None):
    """One optional trusted job lookup; copy only the bounded state vocabulary."""
    observation = None
    if seed_job_id is not None:
        job = queue.status(seed_job_id)
        if (job is None or job["kind"] != "development"
                or job["state"] not in _JOB_STATES):
            raise ValueError("known development seed job required")
        observation = {"kind": "development", "state": job["state"]}

    roles = []
    for role in _ROLES:
        grants = READ_GRANTS.get(role, frozenset()) & READ_SCOPES
        roles.append({
            "role": role,
            "display_name": ("Paper Execution Trader" if role == "execution_trader"
                             else ROLE_NAMES[role]),
            "read_capabilities": sorted(grants),
            "runtime_status": "not_observed",
            "validation_enabled": False,
            "execution_enabled": False,
            "job_observation": (dict(observation) if observation is not None
                                and "jobs:read" in grants else None),
        })
    return {"schema": 1, "scope": "local_read_policy_projection", "roles": roles,
            "paper_execution_enabled": False}
