"""Opt-in host budget for concurrent research workers, outside the EP39 archive."""
from contextlib import contextmanager
from research_model_adapters import PersistentTokenBudget


class WorkerBudget(PersistentTokenBudget):
    """Share the original schema, atomic debit and immutable capacity.

    Bound local SQLite contention for host workers. No application-level
    retries, including on ambiguous commit failures. This wait also applies
    to initialization and reads on this host-only class.
    """

    @contextmanager
    def _connect(self):
        with super()._connect() as conn:
            conn.execute("PRAGMA busy_timeout = 1000")
            yield conn
