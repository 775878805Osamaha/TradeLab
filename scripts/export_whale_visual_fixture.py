"""Build a synthetic mobile witness through the actual original WHALE CLI."""
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "quant_lab"))
from test_solana_mint_evidence import (
    MINT, fixture, largest_fixture, authorities_fixture,
)


def export(folder):
    output = Path(folder)
    output.mkdir()
    with TemporaryDirectory() as tmp:
        base = Path(tmp)
        for mode in ("observed", "missing", "unsupplied"):
            mint = fixture()
            inputs = [("mint", mint), ("largest", largest_fixture())]
            if mode != "unsupplied":
                accounts = authorities_fixture()
                if mode == "missing":
                    accounts["response"]["result"]["value"][1] = None
                inputs.append(("accounts", accounts))
            command = [sys.executable, str(ROOT / "quant_lab" / "quant_desk_evidence.py"),
                       "--onchain-whale-evidence", "--mint", MINT, "--cluster", "devnet",
                       "--source", "research_capture", "--evaluation-ms", "2000",
                       "--max-age-ms", "1000"]
            for label, capture in inputs:
                raw = json.dumps(capture, separators=(",", ":")).encode()
                path = base / (label + ".json")
                path.write_bytes(raw)
                command += [f"--{label}-capture", str(path),
                            f"--{label}-sha256", sha256(raw).hexdigest()]
            result = subprocess.check_output(command, cwd=tmp, timeout=10)
            (output / (mode + ".json")).write_bytes(result)
            pin = json.loads(result)["evidence_sha256"]
            (output / (mode + "-pin.txt")).write_text(pin + "\n")


if __name__ == "__main__":
    export(sys.argv[1])
