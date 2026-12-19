"""Synthetic adapter tests only; no claim of executing Kronos pretrained weights."""
from dataclasses import replace
from decimal import Decimal
from hashlib import sha256
import json
import unittest

from forecast_grid_diagnostic import Opportunity
from kronos_grid_adapter import Candle, Freeze, infer_synthetic_pnl_grid


def example():
    config = Freeze(*("b"*64,)*5, context=8, interval_ms=1000, seeds=(83,124,400))
    entries, contexts = [], {}
    for i, origin in enumerate((10000, 35000, 60000), 1):
        level = 111 + i
        d = Decimal(level)
        side = 1 if i%2 else -1
        entries.append(Opportunity(origin, origin+1000, origin+3000, side, d, d+1,
                                   d+side*3, Decimal(1), (), (d+side,)*22))
        contexts[origin] = tuple(Candle(origin-(7-j)*config.interval_ms, level-.1,
                                        level+.1, level-.2, level, 3., 12.)
                                 for j in range(config.context))
    return config, contexts, entries


def fake_predict(causal, times, *, seed, temperature, top_k, top_p):
    return tuple(Candle(t, causal[-1].close + (seed%9-4)*lead/100.,
                        causal[-1].close+1., causal[-1].close-1.,
                        causal[-1].close + (seed%9-4)*lead/100., 3., 12.)
                 for lead,t in enumerate(times, 1))


def diagnostic(sampler=fake_predict):
    config, contexts, entries = example()
    return infer_synthetic_pnl_grid(contexts, entries, sampler, freeze=config,
                                    freeze_sha256=config.fingerprint())


class AdapterTests(unittest.TestCase):
    def test_550_grid_reuse_seeded_path_once_per_origin(self):
        seen = []
        def counted(*args, **kwargs):
            seen.append((args[0][-1].close_at_ms, kwargs["seed"], len(args[1])))
            self.assertTrue(all(t > args[0][-1].close_at_ms for t in args[1]))
            return fake_predict(*args, **kwargs)
        report = diagnostic(counted)
        self.assertEqual(report["sampling_calls"], 9)
        self.assertEqual(len(set(seen)), len(seen))
        self.assertTrue(all(n == 22 for _, _, n in seen))
        self.assertEqual(len(report["grid"]["cells"]), 550)
        self.assertFalse(report["trade_evidence"])
        self.assertEqual(report["grid"]["unfiltered"]["trades"], 3)
        self.assertEqual(report, diagnostic())

    def test_frozen_sampling_and_causal_data_fail_closed(self):
        config, contexts, entries = example()
        with self.assertRaisesRegex(ValueError, "fingerprint"):
            infer_synthetic_pnl_grid(contexts, entries, fake_predict,
                                     freeze=replace(config, top_k=2), freeze_sha256=config.fingerprint())
        with self.assertRaisesRegex(ValueError, "freeze"):
            replace(config, seeds=(2,2)).fingerprint()
        first=entries[0].signal_at
        for corrupt in (replace(contexts[first][-1], close_at_ms=first+1),
                        replace(contexts[first][-1], close=float("nan")),
                        replace(contexts[first][-1], amount=-1.)):
            bad = {**contexts, first: (*contexts[first][:-1], corrupt)}
            with self.assertRaises(ValueError):
                infer_synthetic_pnl_grid(bad, entries, fake_predict, freeze=config,
                                         freeze_sha256=config.fingerprint())

    def test_rejects_timestamp_and_incomplete_and_nonfinite_outputs(self):
        corruptors = (
            lambda out: out[:-1],
            lambda out: (replace(out[0], close_at_ms=1),*out[1:]),
            lambda out: (replace(out[0], high=0.),*out[1:]),
            lambda out: (replace(out[0], amount=float("inf")),*out[1:]),
        )
        for corrupt in corruptors:
            with self.assertRaisesRegex(ValueError, "horizon|path"):
                diagnostic(lambda *a, **k: corrupt(fake_predict(*a, **k)))


if __name__ == "__main__":
    payload = json.dumps(diagnostic(), sort_keys=True, separators=(",", ":")).encode()
    print(sha256(payload).hexdigest())
