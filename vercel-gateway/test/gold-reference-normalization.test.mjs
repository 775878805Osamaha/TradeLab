import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {normalizeBar} from '../ctrader.mjs';

const reference = JSON.parse(readFileSync(new URL(
  '../../flutter_app/test/fixtures/xauusd_fxcm_tradingview_3m_reference.json',
  import.meta.url,
), 'utf8'));
const priceUnits = s => Number(s.replace('.', '')) * 1000;

test('XAUUSD M3 captured OHLC round-trips through simulated cTrader wire encoding', () => {
  // Re-encode the independently visible prices. This is a decoder regression,
  // not a response from FXCM or a connected cTrader account.
  for (const row of reference.referenceBars) {
    const low = priceUnits(row.low);
    const ms = Date.parse(row.utc);
    assert.equal(ms % 180_000, 0);
    const bar = normalizeBar({
      utcTimestampInMinutes: ms / 60_000,
      low,
      deltaOpen: priceUnits(row.open) - low,
      deltaHigh: priceUnits(row.high) - low,
      deltaClose: priceUnits(row.close) - low,
    });
    assert.equal(bar.timestamp, ms);
    for (const field of ['open', 'high', 'low', 'close']) {
      assert.equal(bar[field].toFixed(2), row[field], `${row.utc} ${field}`);
    }
  }
});
