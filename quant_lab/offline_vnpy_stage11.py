"""Offline vn.py CTA bar-order comparison, with no gateway or external routing."""
from __future__ import annotations

from contextlib import redirect_stdout
from dataclasses import replace
from datetime import datetime, timezone
from decimal import Decimal as D
from errno import EPERM
from hashlib import sha256
from importlib.metadata import version
from io import StringIO
from pathlib import Path
import argparse
import ctypes
import json
import os
import platform
import socket
import tempfile
from time import perf_counter

from offline_engine_comparison import public_binance, synthetic


VN_VERSION = "4.5.0"
CTA_VERSION = "1.4.1"
COMMISSION = D(".001")
TICK = D(".01")
SIDE = ("long", "short")
VOLUME = D("2.5")


def disable_network():
    """Linux no_new_privs + libseccomp; drop socket and process-image syscalls."""
    if platform.system() != "Linux":
        raise RuntimeError("Linux seccomp is required for the external engine run")
    cc = ctypes.CDLL("libseccomp.so.2", use_errno=True)
    libc = ctypes.CDLL(None, use_errno=True)
    cc.seccomp_init.argtypes, cc.seccomp_init.restype = (ctypes.c_uint32,), ctypes.c_void_p
    cc.seccomp_release.argtypes, cc.seccomp_release.restype = (ctypes.c_void_p,), None
    cc.seccomp_syscall_resolve_name.argtypes, cc.seccomp_syscall_resolve_name.restype = (ctypes.c_char_p,), ctypes.c_int
    cc.seccomp_rule_add.argtypes = (ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int, ctypes.c_uint)
    cc.seccomp_load.argtypes = (ctypes.c_void_p,)
    libc.prctl.argtypes = (ctypes.c_int, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_ulong)
    if libc.prctl(38, 1, 0, 0, 0):  # PR_SET_NO_NEW_PRIVS
        raise OSError(ctypes.get_errno(), "cannot set no_new_privs")
    ctx = cc.seccomp_init(0x7FFF0000)  # SCMP_ACT_ALLOW
    if not ctx:
        raise RuntimeError("cannot create seccomp context")
    denied = (
        "socket", "socketpair", "socketcall", "connect", "bind", "listen", "accept", "accept4",
        "sendto", "sendmsg", "sendmmsg", "recvfrom", "recvmsg", "recvmmsg", "shutdown",
        "io_uring_setup", "io_uring_enter", "io_uring_register", "execve", "execveat",
    )
    try:
        for name in denied:
            number = cc.seccomp_syscall_resolve_name(name.encode())
            if number != -1 and cc.seccomp_rule_add(ctx, 0x00050000 | EPERM, number, 0):
                raise RuntimeError(f"seccomp cannot block {name}")
        if cc.seccomp_load(ctx):
            raise RuntimeError("cannot load offline seccomp filter")
    finally:
        cc.seccomp_release(ctx)
    for kind in (socket.AF_INET, socket.AF_UNIX):
        try:
            with socket.socket(kind, socket.SOCK_STREAM):
                raise AssertionError("socket creation must fail")
        except OSError as exc:
            if exc.errno != EPERM:
                raise
    return "Linux no_new_privs and libseccomp; IPv4 and Unix socket creation verified EPERM"


def read_version():
    found = (version("vnpy"), version("vnpy-ctastrategy"))
    if found != (VN_VERSION, CTA_VERSION):
        raise RuntimeError(f"vn.py stage11 expects {(VN_VERSION, CTA_VERSION)}, found {found}")
    return found


def adjust(bars, can_fill):
    if can_fill:
        return bars
    return tuple(
        replace(b, opening=D(100), high=D(102), low=D(98), close=D(100)) if i == 3 else b
        for i, b in enumerate(bars)
    )


def cases(archive=None, checksum=None):
    if bool(archive) != bool(checksum):
        raise ValueError("provide both public archive and checksum")
    synthetic_cases = [
        (f"{side}_gap_slip_{slippage}_volume_{bar_volume}", side, "gap",
         tuple(replace(b, volume=bar_volume) for b in synthetic(side)), slippage)
        for side in SIDE
        for slippage in (D(0), D(".5"))
        for bar_volume in (D(".25"), D(100))
    ]
    synthetic_cases += [
        (f"{side}_exact_touch", side, "limit", adjust(synthetic(side), False), D(0))
        for side in SIDE
    ]
    if not archive:
        return synthetic_cases, None
    bars, source = public_binance(archive, checksum)
    return synthetic_cases + [
        (f"public_binance_{s}_next_open", s, "next_open", bars, D(0)) for s in SIDE
    ], source


def vn_ledger(bars, side, order_type, slippage):
    from vnpy.trader.constant import Exchange, Interval
    from vnpy.trader.object import BarData
    from vnpy_ctastrategy.backtesting import BacktestingEngine
    from vnpy_ctastrategy.template import CtaTemplate

    timeline = [datetime.fromtimestamp(x.time / 1000, timezone.utc) for x in bars]
    signals = []
    engine = BacktestingEngine()
    engine.set_parameters("DEVELOPMENT.LOCAL", Interval.HOUR, timeline[0], float(COMMISSION),
                          float(slippage), 1, float(TICK), capital=1_000_000, end=timeline[-1])
    engine.history_data = [
        BarData(symbol="DEVELOPMENT", exchange=Exchange.LOCAL, interval=Interval.HOUR,
                gateway_name=engine.gateway_name, datetime=dt, volume=float(x.volume),
                open_price=float(x.opening), high_price=float(x.high),
                low_price=float(x.low), close_price=float(x.close))
        for dt, x in zip(timeline, bars)
    ]

    class Probe(CtaTemplate):
        def on_init(self):
            pass

        def on_bar(self, bar):
            i = timeline.index(bar.datetime)
            if i == 1:
                signals.append((i, "entry"))
                submit = self.buy if side == "long" else self.short
                bound = (98 if side == "long" else 102) if order_type == "limit" else (10**7 if side == "long" else 1)
                submit(bound, float(VOLUME))
            if i == 2 and order_type == "gap":
                signals.append((i, "stop"))
                close = self.sell if side == "long" else self.cover
                close(95 if side == "long" else 105, float(VOLUME), stop=True)
            if i == len(bars) - 3 and order_type != "gap":
                signals.append((i, "exit"))
                close = self.sell if side == "long" else self.cover
                close(1 if side == "long" else 10**7, float(VOLUME))

    engine.add_strategy(Probe, {})
    with redirect_stdout(StringIO()) as logs:
        engine.run_backtesting()
        if engine.trade_count != 2 or engine.strategy.pos != 0:
            raise RuntimeError(f"vn.py incomplete case: {logs.getvalue()}")
        pnl = engine.calculate_result()
    trades = [{"bar": timeline.index(t.datetime), "price": D(str(t.price)),
               "quantity": D(str(t.volume)), "offset": t.offset.name, "direction": t.direction.name}
              for t in engine.get_all_trades()]
    totals = {col: D(str(pnl[col].sum())) for col in ("commission", "slippage", "total_pnl", "net_pnl")}
    return {"signals": signals, "trades": trades, "totals": totals}


def independent_expected(bars, side, kind, slippage):
    entry = (D(98) if side == "long" else D(102)) if kind == "limit" else bars[2].opening
    exit_index = 3 if kind == "gap" else len(bars) - 2
    price = bars[exit_index].opening
    gross = (price - entry) * VOLUME * (1 if side == "long" else -1)
    commission = (entry + price) * VOLUME * COMMISSION
    cost = slippage * 2 * VOLUME
    first = "LONG" if side == "long" else "SHORT"
    last = "SHORT" if side == "long" else "LONG"
    return {
        "trades": [
            dict(bar=2, price=entry, quantity=VOLUME, offset="OPEN", direction=first),
            dict(bar=exit_index, price=price, quantity=VOLUME, offset="CLOSE", direction=last),
        ],
        "totals": dict(total_pnl=gross, net_pnl=gross - commission - cost,
                       commission=commission, slippage=cost),
    }


def check_ledger(found, want):
    if found["trades"] != want["trades"]:
        raise AssertionError(f"execution mismatch: {found['trades']} != {want['trades']}")
    for k, expected in want["totals"].items():
        if abs(found["totals"][k] - expected) > D("0.0000001"):
            raise AssertionError(f"PnL mismatch: {k} {found['totals'][k]} != {expected}")


def compare_with_pine(bars, side, kind, slippage):
    """Use the same Pine next-open broker; unsupported limit entries stay explicit."""
    from pine_strategy import PineBroker, StrategyConfig

    if kind == "limit":
        return {"status": "unsupported Pine limit-entry subset; no claim of parity"}
    engine = PineBroker(StrategyConfig(initial_capital=D(1_000_000), default_qty=VOLUME,
                                       tick_size=TICK, commission_percent=COMMISSION * 100,
                                       slippage_ticks=int(slippage / TICK)))
    for i, b in enumerate(bars):
        engine.on_bar_open(i, b.opening, high=b.high, low=b.low, close=b.close)
        engine.mark_close(i, b.close)
        if i == 1:
            engine.entry("entry", side)
        if i == 2 and kind == "gap":
            engine.exit("protective", "entry", stop=95 if side == "long" else 105)
        if i == len(bars)-3 and kind != "gap":
            engine.close("entry")
        engine.on_bar_close(i, b.close)
    if len(engine.closed_trades) != 1:
        raise RuntimeError("Pine comparison expected one closure")
    x = engine.closed_trades[0]
    return {"status": "observed", "entry_bar": x.entry_bar, "exit_bar": x.exit_bar,
            "entry_px": x.entry_price, "exit_px": x.exit_price, "quantity": x.quantity,
            "fee": x.entry_fee + x.exit_fee, "net": x.net_profit}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path)
    parser.add_argument("--checksum", type=Path)
    args = parser.parse_args()
    for key in ("archive", "checksum"):
        path = getattr(args, key)
        if path is not None:
            setattr(args, key, path.resolve())
    lock = disable_network()
    vn, cta = read_version()
    start = perf_counter()
    data, checksum = cases(args.archive, args.checksum)
    results = []
    cwd = Path.cwd()
    # vn.py creates local .vntrader state at import. Redirect its normal
    # configuration path to an empty disposable directory outside the repo.
    with tempfile.TemporaryDirectory(prefix="omx-vnpy-") as tmp:
        old_home = os.environ.get("HOME")
        os.environ["HOME"] = tmp
        os.chdir(tmp)
        try:
            for case, side, kind, bars, slippage in data:
                row = vn_ledger(bars, side, kind, slippage)
                check_ledger(row, independent_expected(bars, side, kind, slippage))
                pine = compare_with_pine(bars, side, kind, slippage)
                if pine["status"] == "observed":
                    entry, exit_ = row["trades"]
                    pine["diff_pine_minus_vnpy"] = {
                        "entry_bar": pine["entry_bar"] - entry["bar"],
                        "exit_bar": pine["exit_bar"] - exit_["bar"],
                        "entry_px": pine["entry_px"] - entry["price"],
                        "exit_px": pine["exit_px"] - exit_["price"],
                        "fee": pine["fee"] - row["totals"]["commission"],
                        "net": pine["net"] - row["totals"]["net_pnl"],
                    }
                results.append({"case": case, "fixture_bars": len(bars), "first_ms": bars[0].time,
                                "last_ms": bars[-1].time, "bar_volume": bars[0].volume,
                                "ledger": row, "comparison_pine": pine})
        finally:
            os.chdir(cwd)
            if old_home is None:
                os.environ.pop("HOME", None)
            else:
                os.environ["HOME"] = old_home
    result_hash = sha256(json.dumps(results, default=str, sort_keys=True).encode()).hexdigest()
    print(json.dumps({"vnpy": vn, "cta": cta, "network_boundary": lock, "gateway_connected": False,
                      "public_archive_sha256": checksum, "result_sha256": result_hash,
                      "fixture_count": len(results), "results": results,
                      "host_seconds_including_imports": perf_counter() - start},
                     default=str, indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
