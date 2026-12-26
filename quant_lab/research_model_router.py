"""Bounded model routing for research suggestions; inputs never grant capabilities."""
from dataclasses import dataclass
import json
import math
from threading import Lock
from time import monotonic
from typing import Callable


MAX_RESPONSE_BYTES = 4096
_FAMILIES = frozenset({"trend", "mean_reversion", "breakout", "momentum"})
_FEATURES = frozenset({"close", "volume", "atr", "rsi", "ema", "return"})


class TransientProviderError(Exception):
    """Adapters may classify a temporary availability fault without exposing details."""


@dataclass(frozen=True)
class ResearchRequest:
    observation_count: int
    available_features: tuple[str, ...]

    def __post_init__(self):
        features = self.available_features
        if (type(self.observation_count) is not int or self.observation_count < 1
                or type(features) is not tuple or not 1 <= len(features) <= len(_FEATURES)
                or any(type(f) is not str or f not in _FEATURES for f in features)
                or len(set(features)) != len(features)):
            raise ValueError("invalid bounded research request")


@dataclass(frozen=True)
class Hypothesis:
    family: str
    feature: str
    window: int


@dataclass(frozen=True)
class Provider:
    name: str
    reservation_tokens: int
    max_output_tokens: int
    request: Callable[[ResearchRequest, int, float], bytes]


@dataclass(frozen=True)
class Attempt:
    provider: str
    reserved_tokens: int
    outcome: str


@dataclass(frozen=True)
class RouteResult:
    hypothesis: Hypothesis | None
    attempts: tuple[Attempt, ...]
    status: str


class TokenBudget:
    """Thread-safe conservative process-local budget; no refund for attempts."""
    def __init__(self, tokens: int):
        if type(tokens) is not int or tokens < 0:
            raise ValueError("budget must be a nonnegative integer")
        self._remaining = tokens
        self._lock = Lock()

    @property
    def remaining(self):
        with self._lock:
            return self._remaining

    def reserve(self, tokens):
        if type(tokens) is not int or tokens < 1:
            raise ValueError("reservation must be a positive integer")
        with self._lock:
            if tokens > self._remaining:
                return False
            self._remaining -= tokens
            return True


def _fields(pairs):
    fields = {}
    for key, value in pairs:
        if key in fields:
            raise ValueError("duplicate field")
        fields[key] = value
    return fields


def _validate(raw, request):
    if type(raw) is not bytes or not 1 <= len(raw) <= MAX_RESPONSE_BYTES:
        raise ValueError("invalid response envelope")
    value = json.loads(raw.decode("utf-8"), object_pairs_hook=_fields)
    if type(value) is not dict or set(value) != {"family", "feature", "window"}:
        raise ValueError("unexpected response schema")
    family, feature, window = (value[k] for k in ("family", "feature", "window"))
    if (type(family) is not str or family not in _FAMILIES
            or type(feature) is not str or feature not in request.available_features
            or type(window) is not int or not 2 <= window <= min(500, request.observation_count)):
        raise ValueError("invalid hypothesis fields")
    return Hypothesis(family, feature, window)


def route_hypothesis(request, providers, budget, *, timeout_seconds, clock=monotonic):
    """Return unvalidated research only; provider adapters must enforce their own I/O timeout.

    Adapters are trusted local code, not model output. No new attempts begin after
    the deadline; late output cannot be accepted. No automatic same-provider retry.
    """
    if (type(request) is not ResearchRequest or not isinstance(budget, TokenBudget)
            or type(timeout_seconds) not in (int, float) or not 0 < timeout_seconds <= 60
            or not math.isfinite(timeout_seconds)
            or type(providers) is not tuple or len(providers) > 8):
        raise ValueError("invalid routing policy")
    seen = set()
    for p in providers:
        if (type(p) is not Provider or type(p.name) is not str or not p.name.isascii()
                or not 1 <= len(p.name) <= 40 or not p.name.replace("-", "").isalnum()
                or p.name in seen or type(p.reservation_tokens) is not int
                or type(p.max_output_tokens) is not int
                or not 1 <= p.max_output_tokens <= p.reservation_tokens <= 100_000
                or not callable(p.request)):
            raise ValueError("invalid or duplicate provider")
        seen.add(p.name)
    deadline = clock() + timeout_seconds
    attempts = []
    for p in providers:
        if clock() >= deadline:
            return RouteResult(None, tuple(attempts), "deadline")
        if not budget.reserve(p.reservation_tokens):
            attempts.append(Attempt(p.name, 0, "budget_skipped"))
            continue
        remaining = deadline - clock()
        hypothesis = None
        try:
            if remaining <= 0:
                raise TimeoutError
            raw = p.request(request, p.max_output_tokens, remaining)
        except TimeoutError:
            outcome = "timeout"
        except TransientProviderError:
            outcome = "unavailable"
        except Exception:
            # Unexpected adapter faults stop the route rather than reclassify a
            # programming/policy error as retryable; never retain exception text.
            attempts.append(Attempt(p.name, p.reservation_tokens, "adapter_fault"))
            return RouteResult(None, tuple(attempts), "adapter_fault")
        else:
            try:
                hypothesis = _validate(raw, request)
            except (ValueError, RecursionError):
                outcome = "invalid_output"
            else:
                outcome = "suggestion"
        if clock() >= deadline:
            attempts.append(Attempt(p.name, p.reservation_tokens, "deadline"))
            return RouteResult(None, tuple(attempts), "deadline")
        attempts.append(Attempt(p.name, p.reservation_tokens, outcome))
        if hypothesis is not None:
            return RouteResult(hypothesis, tuple(attempts), "unvalidated_suggestion")
    status = "budget_exhausted" if attempts and all(a.reserved_tokens == 0 for a in attempts) else "no_suggestion"
    return RouteResult(None, tuple(attempts), status)


def offline_baseline(request, max_output_tokens, remaining_seconds):
    """Deterministic no-network baseline, not an AI model or validation result."""
    if max_output_tokens < 32:
        raise TransientProviderError
    feature = next((f for f in ("ema", "close", "return") if f in request.available_features), None)
    if feature is None or request.observation_count < 2:
        raise TransientProviderError
    return json.dumps(dict(family="trend", feature=feature,
                           window=min(20, request.observation_count))).encode("utf-8")


def main(argv=None):
    import argparse
    from dataclasses import asdict

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--observations", required=True, type=int)
    parser.add_argument("--feature", choices=sorted(_FEATURES), action="append", required=True)
    parser.add_argument("--token-budget", required=True, type=int)
    args = parser.parse_args(argv)
    try:
        budget = TokenBudget(args.token_budget)
        result = route_hypothesis(
            ResearchRequest(args.observations, tuple(args.feature)),
            (Provider("offline-baseline", 64, 32, offline_baseline),),
            budget,
            timeout_seconds=1,
        )
    except ValueError as exc:
        parser.error(str(exc))
    print(json.dumps({"schema": 1, "mode": "deterministic_offline_no_model",
                      "remaining_tokens": budget.remaining, **asdict(result)}, sort_keys=True))
    return 0 if result.hypothesis is not None else 2


if __name__ == "__main__":
    raise SystemExit(main())
