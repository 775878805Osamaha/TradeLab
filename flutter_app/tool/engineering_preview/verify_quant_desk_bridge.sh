#!/usr/bin/env bash
# Linux synthetic transport smoke; no APK, external services, or broker keys.
set -euo pipefail
cd "$(dirname "$0")/../.."
root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
mkdir -m 700 "$root/jobs"
export PYTHONDONTWRITEBYTECODE=1
PYTHONPATH=../quant_lab python - "$root" <<'PY'
import json
from pathlib import Path
import sys

from test_desk_agent_bridge import provision

root = Path(sys.argv[1])
_, request = provision(root)
(root / "editor.json").write_text(json.dumps({"version": 1, "scripts": [{
    "id": "linux-witness",
    "title": "Archive Pine witness",
    "source": request["source"],
    "kind": "strategy",
    "enabled": True,
    "inputs": {},
}]}), encoding="utf-8")
PY
flutter test --no-pub --concurrency=1 test/preview34_quant_agent_journey_test.dart \
  --dart-define=TRADELAB_RESEARCH_PYTHON="$(command -v python)" \
  --dart-define=TRADELAB_RESEARCH_MODULE_DIR="$(cd ../quant_lab && pwd)" \
  --dart-define=TRADELAB_RESEARCH_STATE_DIR="$root/jobs" \
  --dart-define=TRADELAB_RESEARCH_ARCHIVE_CONFIG="$root/provision.json" \
  --dart-define=TRADELAB_RESEARCH_PINE_WORKSPACE="$root/editor.json"
