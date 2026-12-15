"""Emit local, synthetic-price proof from the actual closed-history protocol.

Development fixture only; does not read files, hit an exchange, use private
strategies, or change the app's verified archive or permissions.
"""
import json
from .monthly_risk import DAY_MS
from .test_monthly_risk import DeepRiskTests, MAR, SOURCE


def main():
    lab = DeepRiskTests()
    closed_at = MAR + DAY_MS
    coverage = lab.witness(closed_at, metadata=True)
    receipt = lab.witness(closed_at)
    if not coverage.get("ok") or not receipt.get("ok"):
        raise RuntimeError("Monthly risk witness failed")
    print(json.dumps({"source": SOURCE, "coverage": coverage, "result": receipt},
                     sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    main()
