"""Fixed Preview-only entrypoint: inputs and authentication never cross Binder."""
import os
from pathlib import Path

from .full_context_ipc import serve_fixed_synthetic


def run_fixed(home, inbound, outbound):
    os.umask(0o077)  # Dedicated process only, not Flutter's process.
    state = Path(home)
    with os.fdopen(inbound, "rb", closefd=False) as incoming, \
            os.fdopen(outbound, "wb", closefd=False) as outgoing:
        serve_fixed_synthetic(state, incoming, outgoing, persistent=True)
