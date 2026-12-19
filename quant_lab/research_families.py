"""Predeclared long-only hypotheses; development only, independent of Pine and orders."""
from dataclasses import asdict, dataclass
from itertools import product
from math import isfinite

from lab import POLICY, acceptable, score, simulate
from pipeline import assess, bounds, scope


FAMILIES = (
    "time_series_momentum", "donchian_breakout", "mean_reversion",
    "atr_range_expansion",
)


@dataclass(frozen=True)
class FamilyIdea:
    family: str
    lookback: int
    persistence: int
    threshold: float

    @property
    def slow(self):
        # Match the shared stress gate's need for enough bars beyond warmup.
        return self.lookback + self.persistence


def catalog():
    """24 fixed parameter combinations per family, predeclared before any run."""
    return [FamilyIdea(family, n, stay, threshold)
            for family, thresholds in (
                ("time_series_momentum", (0., .001, .003)),
                ("donchian_breakout", (0., .001, .003)),
                ("mean_reversion", (.005, .01, .02)),
                ("atr_range_expansion", (1.25, 1.5, 2.)),
            )
            for n, stay, threshold in product((8, 16, 24, 40), (2, 5), thresholds)]


def positions(bars, idea):
    """Close-confirmed signals. Prior windows exclude the decision candle."""
    if (idea.family not in FAMILIES or type(idea.lookback) is not int
            or type(idea.persistence) is not int or idea.lookback < 2
            or idea.persistence < 1 or not isfinite(idea.threshold)
            or idea.threshold < 0):
        raise ValueError("invalid research hypothesis")
    targets = []
    until = -1
    n = idea.lookback
    for i, b in enumerate(bars):
        if i >= n + (idea.family == "atr_range_expansion"):
            prior = bars[i-n:i]
            if idea.family == "time_series_momentum":
                enter = b.close > prior[0].close * (1 + idea.threshold)
            elif idea.family == "donchian_breakout":
                enter = b.close > max(x.high for x in prior)*(1+idea.threshold)
            elif idea.family == "mean_reversion":
                midpoint = sum(x.close for x in prior)/n
                enter = b.close < midpoint*(1-idea.threshold)
                if i <= until and b.close >= midpoint:
                    until = -1
            else:
                # Prior average true range; no future bar, and not Wilder ATR.
                ranges = [max(row.high-row.low, abs(row.high-prev.close),
                              abs(row.low-prev.close))
                          for prev,row in zip(bars[i-n-1:i-1], prior)]
                atr = sum(ranges)/len(ranges)
                enter = atr > 0 and b.close-b.open > idea.threshold*atr and b.close > prior[-1].high
            if i > until and enter:
                until = i + idea.persistence - 1
        targets.append(i <= until)
    return targets


def simulate_family(bars, idea, cost_multiplier=1., policy=POLICY, *, capture=False):
    return simulate(bars, idea, cost_multiplier, policy,
                    capture=capture, targets=positions(bars, idea))


def development_families(data, planned_bars):
    """Rank on 60%; validate top-12 on the next 20%; never open final data."""
    bh = bounds(data)
    if type(planned_bars) is not int or planned_bars < 500 or bh["bars"] != planned_bars*4//5:
        raise ValueError("requires exactly the planned 80% development slice")
    split = planned_bars*3//5
    train, validation = data.bars[:split], data.bars[split:]
    ideas = catalog()
    ranked = []
    for idea in ideas:
        metric = simulate_family(train, idea)
        if acceptable(metric):
            ranked.append((score(metric), idea, metric))
    ranked.sort(key=lambda x:x[0], reverse=True)
    proposals = [{"idea":asdict(idea), "train":metric,
                  "validation":assess(validation, idea, simulator=simulate_family)}
                 for _,idea,metric in ranked[:12]]
    # Existing sealed evaluator accepts only the legacy SMA candidate shape;
    # never promote these hypotheses under that contract.
    return {"schema":1, "stage":"development_families_v1", "execution":"offline_only",
            "planned_bars":planned_bars, "train_bars":split,
            "validation_bars":len(validation), "source_scope":list(scope(data)),
            "data_receipt":data.receipt, "policy":asdict(POLICY),
            "development_window":bh, "independent_strategy_families":len(FAMILIES),
            "variants_tested":len(ideas), "train_passed":len(ranked),
            "validation_passed":sum(x["validation"]["passed"] for x in proposals),
            "candidates":proposals, "selected":None, "risk_approval":False,
            "sealed_evaluator_compatible":False, "live_trading":False}
