"""Run only the 13 reviewed, byte-pinned Awesome Claude Trading examples offline."""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from time import perf_counter

from offline_vnpy_stage11 import disable_network


PIN = "4c1ddb2f9cc33f467e179cd5efd3461968863919"
REVIEWED = {
    "qtlib.py": "8a2bf70021fe4012780f01871401032c37339c3df82b5babe99dac54fbdc23d2",
    "strategies/betting_against_beta.py": "ec55ee8a7b3421777e7f113794e97124207131089bfc7a8c7da5a19b8838f5e8",
    "strategies/crypto_trend.py": "450db42d92027272a81a089f835f4d042600a3a375fb6d37289e202f16c71e39",
    "strategies/dual_momentum.py": "8873d919ed9950c42172ae4a1d93bbcbddb9171f25a6c4f99cfa05fa3df38f31",
    "strategies/gtaa_trend_filter.py": "f3457277b801618eb2b0ecec3f35d652b5ed57bae6e9ac370d843eb16bfbce52",
    "strategies/low_volatility.py": "c574fec7295b91a1abffdfd2a16ccf9402d61b8326f0d43d383de1a715ad46c9",
    "strategies/momentum_cross_sectional.py": "f4c38f11772be1d8ecfdb432ac835b9b85f5cb5630bc7a1c25974d7e5a31844f",
    "strategies/overnight_vs_intraday.py": "362106e638067435b68ec5234f4acfb9e9f84818848fca288a91d476575ecaa9",
    "strategies/pairs_trading.py": "afa2d0302721e749ecd64347dd80ee5ef4eda79aa1b8ebf4f17dcda53b0b05f1",
    "strategies/risk_parity.py": "61856bb54907bf60eb7d330937950267e7f013328d117be795117151a44eb9c2",
    "strategies/short_term_reversal.py": "7a79e03f27b470ab4d4aba8b1c173dd679a90bf8202ea26fe47c82c9622f0c54",
    "strategies/time_series_momentum.py": "7887a00177ca9903347d301fb98281d38f5f51b52136995f6c263fb608aaa440",
    "strategies/turn_of_month.py": "d599696e1ce3a22664df23a71478f429a244b74447d620ff55fd05e1d9040cb3",
    "strategies/volatility_targeting.py": "9608cd238139486410bf742565ec902a05cabb181e755c173b6591b6580b17e7",
}


def verify(source):
    p = Path(source) / "code"
    wanted = {}
    for rel, expected in REVIEWED.items():
        path = p / rel
        if p.is_symlink() or path.is_symlink() or path.parent.is_symlink() or not path.is_file():
            raise ValueError(f"missing regular reviewed source: {rel}")
        payload = path.read_bytes()
        if len(payload) > 32768 or sha256(payload).hexdigest() != expected:
            raise ValueError(f"reviewed source hash mismatch: {rel}")
        wanted[rel] = payload
    return wanted


def run(source):
    # Copy only the 14 exact reviewed files. Unlike running from a checkout,
    # this does not put arbitrary sibling modules on sys.path.
    wanted = verify(source)
    paths = [rel for rel in sorted(wanted) if rel.startswith("strategies/")]
    entrypoint = Path(__file__).resolve()
    with tempfile.TemporaryDirectory(prefix="omx-knowledge-") as temp:
        home = Path(temp)
        code = home / "code"
        for rel, payload in wanted.items():
            file = code / rel
            file.parent.mkdir(exist_ok=True, parents=True)
            file.write_bytes(payload)
        env = {k: os.environ[k] for k in ("PATH", "PYTHONPATH", "LANG") if k in os.environ}
        env.update(HOME=temp, PYTHONDONTWRITEBYTECODE="1", PYTHONHASHSEED="0",
                   OPENBLAS_NUM_THREADS="1", OMP_NUM_THREADS="1")
        start = perf_counter()
        rows = []
        for rel in paths:
            limits = (15, 25) if rel != "strategies/overnight_vs_intraday.py" else (None,)
            for basis_points in limits:
                cmd = [sys.executable, str(entrypoint), str(code), "--child", rel]
                if basis_points is not None:
                    cmd += ["--basis-points", str(basis_points)]
                result = subprocess.run(cmd, cwd=home, env=env, capture_output=True, text=True, timeout=20)
                if result.returncode or not result.stdout.strip():
                    raise RuntimeError(f"upstream example failed: {rel}; {result.stderr}")
                rows.append({"file": rel, "synthetic_cost_input_bps": basis_points,
                             "stdout_sha256": sha256(result.stdout.encode()).hexdigest(),
                             "report_lines": len(result.stdout.splitlines())})
        digest = sha256(json.dumps(rows, sort_keys=True).encode()).hexdigest()
        return dict(pinned_commit=PIN, scope="upstream synthetic data only; not an investment result",
                    unique_programs=len(paths), run_count=len(rows), programs=rows,
                    result_sha256=digest, host_seconds=perf_counter()-start)


def run_child(code, rel, basis_points):
    if rel not in REVIEWED or not rel.startswith("strategies/"):
        raise ValueError("unreviewed script")
    # Check again immediately before running, including shared imports.
    paths = verify(Path(code).parent)
    if paths[rel] != (Path(code) / rel).read_bytes():
        raise ValueError("unreviewed content")
    disable_network()
    script = Path(code) / rel
    sys.argv = [str(script), "--synthetic", "--end", "2025-12-31"]
    if basis_points is not None:
        sys.argv += ["--cost-bps", str(basis_points)]
    runpy.run_path(str(script), run_name="__main__")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--child")
    parser.add_argument("--basis-points", type=int, choices=(15, 25))
    args = parser.parse_args()
    if args.child:
        run_child(args.source, args.child, args.basis_points)
    else:
        print(json.dumps(run(args.source), indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
