"""Fixed Preview-only entrypoint: inputs and authentication never cross Binder."""
from contextlib import contextmanager
import os
from pathlib import Path

from .full_context_ipc import prepared_fixed_synthetic


@contextmanager
def prepare_fixed(home, inbound, outbound):
    """Prepare the private, exclusively locked workspace before Android ACK."""
    os.umask(0o077)  # Dedicated process only, not Flutter's process.
    state = Path(home)
    with os.fdopen(inbound, "rb", closefd=False) as incoming, \
            os.fdopen(outbound, "wb", closefd=False) as outgoing, \
            prepared_fixed_synthetic(state, incoming, outgoing, persistent=True) as run:
        yield run
