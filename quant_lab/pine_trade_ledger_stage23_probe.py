"""Render Pine v5/v6 native evidence collectors; this does not create native results."""
from argparse import ArgumentParser
from hashlib import sha256
import sys

from pine_close_rule_stage22_probe import source as base_source


def source(version, cap, rule):
    # Keep the Stage 22 orders/market window untouched and add read-only logs.
    s = base_source(version, cap, rule).replace("Stage 22 |", "Stage 23 ledger |")
    s = s.replace("OMXCLOSE22", "OMXLEDGER23")
    prefix = f"OMXLEDGER23|{version}|{cap}|{rule}"
    marker = "    if strategy.closedtrades > seen\n"
    s = s.replace(marker, f'''    if strategy.opentrades > 0
        for n = 0 to strategy.opentrades - 1
            log.info("{prefix}|O|" + str.tostring(time, "#") + "|" + fmt(n) + "|" + strategy.opentrades.entry_id(n) + "|" + fmt(strategy.opentrades.size(n)) + "|" + fmt(strategy.opentrades.entry_bar_index(n)-firstBar) + "|" + fmt(strategy.opentrades.entry_price(n)) + "|" + fmt(strategy.opentrades.commission(n)))
''' + marker)
    marker = "        seen := strategy.closedtrades"
    return s.replace(marker, f'''            log.info("{prefix}|X|" + str.tostring(time, "#") + "|" + fmt(n) + "|" + strategy.closedtrades.exit_id(n))
''' + marker)


def main():
    p = ArgumentParser(description=__doc__)
    p.add_argument("version", type=int, choices=(5, 6))
    p.add_argument("cap", type=int, choices=range(2, 9))
    p.add_argument("rule", choices=("FIFO", "ANY"))
    cfg = p.parse_args()
    data = source(cfg.version, cfg.cap, cfg.rule).encode()
    sys.stderr.write(f"script_sha256={sha256(data).hexdigest()}\n")
    sys.stdout.buffer.write(data)


if __name__ == "__main__":
    main()
