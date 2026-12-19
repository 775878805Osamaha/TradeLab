"""Versioned read API role matrix. No role grants paper, holdout, or writes."""
from types import MappingProxyType

# Role names are contracts for a human-operated service, not evidence that
# agents are running. Worker/holdout OS isolation is a separate boundary.
ROLE_NAMES=MappingProxyType({
    "chief_of_staff":"Chief of Staff",
    "market_scout":"Market Scout",
    "strategy_researcher":"Strategy Researcher",
    "independent_validator":"Judge / Independent Validator",
    "strategy_optimizer":"Strategy Optimizer",
    "portfolio_manager":"Portfolio Manager",
    "risk_officer":"Risk Officer",
    "execution_trader":"Execution Trader",
    "performance_analyst":"Performance Analyst",
    "learning_agent":"Learning Agent",
    "data_engineer":"Data Engineer",
    "infrastructure_engineer":"Infrastructure Engineer",
    "quant_auditor":"Quant Auditor",
})
OWNER="owner"
READ_SCOPES=frozenset({"dashboard:read","jobs:read","reports:read","roles:read","datasets:read"})
READ_GRANTS=MappingProxyType({
    OWNER:READ_SCOPES,
    "chief_of_staff":frozenset({"dashboard:read","jobs:read","reports:read"}),
    "market_scout":frozenset({"dashboard:read"}),
    "strategy_researcher":frozenset({"jobs:read","reports:read"}),
    "independent_validator":frozenset({"jobs:read","reports:read"}),
    "strategy_optimizer":frozenset({"jobs:read","reports:read"}),
    "portfolio_manager":frozenset({"reports:read"}),
    "risk_officer":frozenset({"dashboard:read"}),
    "execution_trader":frozenset(),
    "performance_analyst":frozenset({"reports:read"}),
    "learning_agent":frozenset({"reports:read"}),
    "data_engineer":frozenset({"jobs:read","datasets:read"}),
    "infrastructure_engineer":frozenset({"dashboard:read","jobs:read"}),
    "quant_auditor":READ_SCOPES,
})


def permits(role, capability):
    return capability in READ_GRANTS.get(role,())
