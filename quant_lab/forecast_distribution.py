"""Score frozen scalar forecast ensembles without fitting or claiming OOS status."""
from dataclasses import dataclass
import math
from statistics import fmean


def _finite(value):
    if type(value) not in (int, float):
        raise ValueError("expected a finite numeric value")
    try:
        value = float(value)
    except OverflowError as exc:
        raise ValueError("expected a finite numeric value") from exc
    if not math.isfinite(value):
        raise ValueError("expected a finite numeric value")
    return value


def _samples(values):
    values = tuple(sorted(_finite(value) for value in values))
    if not values:
        raise ValueError("forecast ensemble must not be empty")
    return values


def _quantile(sorted_values, probability):
    rank = probability * (len(sorted_values) - 1)
    lo, hi = math.floor(rank), math.ceil(rank)
    if lo == hi:
        return sorted_values[lo]
    weight = rank - lo
    return _finite((1 - weight) * sorted_values[lo] + weight * sorted_values[hi])


def empirical_quantile(values, probability):
    """Hyndman-Fan type 7 (linear interpolation), including point ensembles."""
    probability = _finite(probability)
    if not 0 <= probability <= 1:
        raise ValueError("quantile probability must be in [0, 1]")
    return _quantile(_samples(values), probability)


def interval_score(actual, lo, hi, coverage):
    """Winkler interval score; smaller is better, endpoints are inclusive."""
    actual, lo, hi, coverage = map(_finite, (actual, lo, hi, coverage))
    if lo > hi or not 0 < coverage < 1:
        raise ValueError("invalid interval")
    penalty = max(lo - actual, actual - hi, 0)
    return _finite(hi - lo + 2 * penalty / (1 - coverage))


@dataclass(frozen=True)
class ForecastCase:
    origin: int
    target: int
    horizon: int
    reference: float
    actual: float
    samples: tuple[float, ...]
    baseline_samples: tuple[float, ...]


def persistence(reference):
    """No-change point baseline, a degenerate ensemble with P(increase)=0."""
    return (_finite(reference),)


def historical_change(reference, prior_levels, horizon):
    """Supply only levels available at the origin, ending at reference."""
    reference = _finite(reference)
    prior_levels = tuple(map(_finite, prior_levels))
    if type(horizon) is not int or horizon <= 0 or len(prior_levels) <= horizon:
        raise ValueError("baseline needs more causal levels than horizon")
    if reference != prior_levels[-1]:
        raise ValueError("baseline last level must equal reference")
    return tuple(_finite(reference + (later - earlier))
                 for earlier, later in zip(prior_levels, prior_levels[horizon:]))


def _crps(actual, samples):
    # Integrate squared CDF error across adjacent sorted coordinates. This
    # computes empirical CRPS with equal masses, without quadratic pairs or
    # cancellation between absolute error and the ensemble distance.
    count = len(samples)
    previous = min(samples[0], actual)

    def segments():
        nonlocal previous
        for rank, value in enumerate(samples):
            p = rank / count
            if previous < actual < value:
                yield _finite(actual - previous) * p ** 2
                yield _finite(value - actual) * (1 - p) ** 2
            elif value > previous:
                delta = p if value <= actual else 1 - p
                yield _finite(value - previous) * delta ** 2
            previous = max(previous, value)
        if previous < actual:
            yield _finite(actual - previous)

    return _finite(math.fsum(segments()))


def empirical_crps(actual, samples):
    """CRPS of the equally weighted empirical CDF; smaller is better.

    This is ordinary empirical CRPS, not a finite-ensemble bias correction
    or an independence test. See Gneiting & Raftery (2007), section 4.2,
    https://doi.org/10.1198/016214506000001437.
    """
    return _crps(_finite(actual), _samples(samples))


def _score(entries, coverage, bins):
    abs_err, squares, brier, intervals, widths, hits, crps = ([] for _ in range(7))
    buckets = [[] for _ in range(bins)]
    low_tail = (1 - coverage) / 2
    for actual, reference, samples in entries:
        lo = _quantile(samples, low_tail)
        hi = _quantile(samples, 1 - low_tail)
        point = _quantile(samples, .5)
        error = _finite(point - actual)
        p = sum(value > reference for value in samples) / len(samples)
        up = int(actual > reference)
        abs_err.append(abs(error))
        squares.append(_finite(error * error))
        brier.append((p - up) ** 2)
        intervals.append(interval_score(actual, lo, hi, coverage))
        widths.append(hi - lo)
        hits.append(lo <= actual <= hi)
        crps.append(_crps(actual, samples))
        buckets[min(int(p * bins), bins - 1)].append((p, up))
    reliability = [
        {"lower": i / bins, "upper": (i + 1) / bins, "n": len(bucket),
         "mean_probability": fmean(p for p, _ in bucket) if bucket else None,
         "observed_frequency": fmean(up for _, up in bucket) if bucket else None}
        for i, bucket in enumerate(buckets)
    ]
    return {"n": len(entries), "mae": fmean(abs_err), "rmse": math.sqrt(fmean(squares)),
            "crps": fmean(crps), "up_brier": fmean(brier), "mean_interval_score": fmean(intervals),
            "mean_interval_width": fmean(widths), "empirical_coverage": fmean(hits),
            "reliability": reliability}


def evaluate_distribution(cases, *, source_label, coverage=.8, bins=5):
    """Return matched per-horizon scores; validate provenance outside this function.

    origin/target are increasing integer coordinates supplied by the caller. Horizon
    is a separate step count (e.g. irregular sessions). Up means strictly greater
    than reference; ties count as not up. Input rows need not be independent.
    """
    if not isinstance(source_label, str) or not source_label.strip():
        raise ValueError("source_label is required and is not verified by scorer")
    coverage = _finite(coverage)
    if not 0 < coverage < 1 or type(bins) is not int or not 1 <= bins <= 100:
        raise ValueError("invalid scoring configuration")
    groups, seen = {}, set()
    for case in cases:
        coords = (case.origin, case.target, case.horizon)
        if (any(type(value) is not int for value in coords)
                or not case.origin < case.target or case.horizon <= 0):
            raise ValueError("invalid forecast window")
        key = (case.origin, case.horizon)
        if key in seen:
            raise ValueError("duplicate origin and horizon")
        seen.add(key)
        actual, reference = map(_finite, (case.actual, case.reference))
        model, baseline = groups.setdefault(case.horizon, ([], []))
        model.append((actual, reference, _samples(case.samples)))
        baseline.append((actual, reference, _samples(case.baseline_samples)))
    if not groups:
        raise ValueError("no evaluation cases")
    return {"source_label": source_label, "nominal_interval_coverage": coverage,
            "probability_event": "target strictly greater than reference",
            "horizons": {h: {"model": _score(model, coverage, bins),
                             "baseline": _score(baseline, coverage, bins)}
                         for h, (model, baseline) in sorted(groups.items())}}
