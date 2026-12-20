"""Offline validation of fixed training coefficients. Requires the pinned archive."""
from pathlib import Path
import json
import sys
from arch import arch_model
import pandas as pd
import numpy as np
from january_risk import development

root = Path(__file__).resolve().parents[1]/'flutter_app/assets/research'
report = json.loads((root/'january-risk.json').read_text())
prices = np.array([b.close for b in development(sys.argv[1])])
x = 100*(prices[1:]/prices[:-1]-1)
cut = report['training_bars'] - 1
start = cut + report['embargo']
forecast = report['first_forecast']
observed = x[start:]**2


def score(variance):
    if len(variance)!=len(observed) or not np.isfinite(variance).all() or min(variance)<=0:
        raise ValueError("invalid forecast")
    return dict(n=len(variance), mse_percent_squared_variance=float(np.mean((variance-observed)**2)),
                qlike_without_constant=float(np.mean(np.log(variance)+observed/variance)))


result = {"baseline":score(np.full(len(observed),(100*forecast["baseline_sigma"])**2))}
for name,meta in forecast["models"].items():
    if meta["status"]!="ok":
        result[name] = dict(rejected=meta["status"])
        continue
    def fixed(prefix):
        model = arch_model(prefix, mean="Zero", vol="GARCH" if name=="GJR-GARCH" else name,
                           p=1,o=int(name=="GJR-GARCH"),q=int(name!="ARCH"),rescale=False)
        return np.asarray(model.fix(pd.Series(meta["parameters"])).conditional_volatility)**2
    full = fixed(x)
    np.testing.assert_allclose(full[cut],(100*meta["next_sigma"])**2,rtol=1e-8)
    for point in [start+1,start+97,len(x)-1]:
        changed = x.copy()
        changed[point-1:] *= -3
        np.testing.assert_allclose(full[:point],fixed(changed)[:point],rtol=1e-10,atol=1e-12)
    result[name] = score(full[start:])
print(json.dumps(result, indent=2, allow_nan=False))
