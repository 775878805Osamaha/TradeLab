"""Exercise the compiled Hummingbot OrderBook core with synthetic L2 only."""
from __future__ import annotations

from hashlib import sha256
from importlib.metadata import version
from time import perf_counter
import json

from offline_vnpy_stage11 import disable_network


PIN = "20261118"
WHEEL = "ddc557e48a45bbf1d26dc1b78aaa318ecca553eced1e48e947b45f52a939949c"
BIDS = ((99.99, .25), (99.98, 1))
ASKS = ((100, .25), (100.01, .75), (100.2, 1))
DIFF = ((100, 0), (100.01, .5))


def price_volume(rows):
    return [[round(r.price, 8), round(r.amount, 8), int(r.update_id)] for r in rows]


def run():
    from hummingbot.core.data_type.order_book import OrderBook
    from hummingbot.core.data_type.order_book_message import OrderBookMessage, OrderBookMessageType

    snapshot = OrderBookMessage(OrderBookMessageType.SNAPSHOT,
                                dict(update_id=10, trading_pair="SYNTHETIC-USD", bids=BIDS, asks=ASKS), 1.0)
    diff = OrderBookMessage(OrderBookMessageType.DIFF,
                            dict(update_id=11, trading_pair="SYNTHETIC-USD", bids=(), asks=DIFF), 2.0)

    book = OrderBook()
    book.apply_snapshot(snapshot.bids, snapshot.asks, snapshot.update_id)
    buy = price_volume(book.simulate_buy(1))
    sell = price_volume(book.simulate_sell(1))
    insufficient = price_volume(book.simulate_buy(3))
    quote = book.get_vwap_for_volume(True, 1.0)
    vwap = round(quote.result_price, 8)
    target = book.get_price_for_volume(True, 1.0)
    repeated_buy = price_volume(book.simulate_buy(1))
    book.apply_diffs(diff.bids, diff.asks, diff.update_id)
    after = price_volume(book.simulate_buy(1))

    restored = OrderBook()
    restored.restore_from_snapshot_and_diffs(snapshot, [diff])
    restored_buy = price_volume(restored.simulate_buy(1))
    ledger = dict(buy=buy, sell=sell, request_three=insufficient, repeat_buy=repeated_buy,
                  vwap=vwap, result_volume=quote.result_volume, marginal_price=target.result_price,
                  after_diff=after, restored_buy=restored_buy, latest_diff=book.last_diff_uid,
                  recovery_latest_diff=restored.last_diff_uid)
    expected = dict(buy=[[100.0, .25, 10], [100.01, .75, 10]],
                    sell=[[99.99, .25, 10], [99.98, .75, 10]],
                    request_three=[[100.0, .25, 10], [100.01, .75, 10], [100.2, 1.0, 10]],
                    repeat_buy=[[100.0, .25, 10], [100.01, .75, 10]],
                    vwap=100.0075, result_volume=1.0, marginal_price=100.01,
                    after_diff=[[100.01, .5, 11], [100.2, .5, 10]],
                    restored_buy=[[100.01, .5, 11], [100.2, .5, 10]],
                    latest_diff=11, recovery_latest_diff=11)
    if ledger != expected:
        raise AssertionError(f"native order book mismatch: {ledger}")
    return ledger


def main():
    lock = disable_network()
    if version("hummingbot") != PIN:
        raise RuntimeError(f"expected Hummingbot wheel {PIN}")
    start = perf_counter()
    ledger = run()
    digest = sha256(json.dumps(ledger, sort_keys=True).encode()).hexdigest()
    print(json.dumps(dict(version=PIN, wheel_sha256=WHEEL, no_network=lock,
                          external_orders=False, source="11 ledger fields from deterministic compiled synthetic L2 checks",
                          ledger=ledger, result_sha256=digest, host_seconds=perf_counter()-start),
                     indent=2, sort_keys=True))


if __name__ == "__main__":
    main()
