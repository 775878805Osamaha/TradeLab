// Modified by TradeLab. Trend Workbench structural excerpt, Copyright 2026 DeFi狙击手, Apache-2.0. See LICENSE and NOTICE.
const overlap = (a, b) => Math.max(a.low, b.low) <= Math.min(a.high, b.high);
const contains = (a, b) => a.high >= b.high && a.low <= b.low || b.high >= a.high && b.low <= a.low;
const point = (bar, price) => ({ index: bar.index, time: bar.time, price });
const bounds = (line) => line.priceRange ?? { high: Math.max(line.from.price, line.to.price), low: Math.min(line.from.price, line.to.price) };
const validRange = (line) => {
  const r = line.priceRange;
  return !r || Number.isFinite(r.low) && Number.isFinite(r.high) && r.low > 0 && r.low <= Math.min(line.from.price, line.to.price) && r.high >= Math.max(line.from.price, line.to.price) && r.lowPoint?.price === r.low && r.highPoint?.price === r.high && [r.lowPoint, r.highPoint].every((p) => p.index >= line.from.index && p.index <= line.to.index && p.time >= line.from.time && p.time <= line.to.time);
};
function constituentRange(lines, start, end) {
  const points = lines.slice(start, end).flatMap((line) => [line.from, line.to]);
  const lowPoint = points.reduce((a, b) => b.price <= a.price ? b : a), highPoint = points.reduce((a, b) => b.price >= a.price ? b : a);
  return { low: lowPoint.price, high: highPoint.price, lowPoint: { ...lowPoint }, highPoint: { ...highPoint } };
}
function confirmedRuns(lines) {
  const runs = [];
  let run = [];
  for (const line of lines) {
    const valid = line.confirmed && line.from.index < line.to.index && line.from.time < line.to.time && line.confirmedAt >= line.to.index && validRange(line) && [line.from.price, line.to.price].every((p) => Number.isFinite(p) && p > 0) && (line.direction === "up" ? line.to.price > line.from.price : line.to.price < line.from.price);
    if (!valid) {
      run = [];
      continue;
    }
    const prev = run.at(-1);
    if (prev && (prev.to.index !== line.from.index || prev.to.time !== line.from.time || prev.to.price !== line.from.price || prev.direction === line.direction)) run = [];
    if (!run.length) runs.push(run);
    run.push(line);
  }
  return runs;
}
function validClosed(candles, start = 0) {
  const bars = [];
  let invalid = 0;
  for (let index = start; index < candles.length; index++) {
    const b = candles[index];
    if (b.closed === false) continue;
    if (![b.time, b.open, b.high, b.low, b.close, b.volume].every(Number.isFinite) || b.low <= 0 || b.high < Math.max(b.open, b.close) || b.low > Math.min(b.open, b.close) || b.volume < 0 || bars.length && b.time <= bars[bars.length - 1].time) {
      invalid++;
      continue;
    }
    bars.push({ ...b, index });
  }
  return { bars, invalid };
}
function mergeInclusions(candles) {
  return mergeIndexed(validClosed(candles).bars);
}
function mergeIndexed(bars, out = [], firstClose = bars[0]?.close) {
  for (const bar of bars) {
    const fresh = { high: bar.high, low: bar.low, highPoint: point(bar, bar.high), lowPoint: point(bar, bar.low), startIndex: bar.index, endIndex: bar.index, direction: "up" };
    const prev = out[out.length - 1];
    if (!prev) {
      out.push(fresh);
      continue;
    }
    let direction = prev.direction;
    if (out.length > 1) direction = prev.high > out[out.length - 2].high ? "up" : "down";
    else if (!contains(prev, fresh)) direction = fresh.high > prev.high ? "up" : "down";
    else direction = bar.close >= firstClose ? "up" : "down";
    if (contains(prev, fresh)) {
      const up = direction === "up";
      const takeHigh = up ? fresh.high >= prev.high : fresh.high <= prev.high;
      const takeLow = up ? fresh.low >= prev.low : fresh.low <= prev.low;
      out[out.length - 1] = {
        high: takeHigh ? fresh.high : prev.high,
        low: takeLow ? fresh.low : prev.low,
        highPoint: takeHigh ? fresh.highPoint : prev.highPoint,
        lowPoint: takeLow ? fresh.lowPoint : prev.lowPoint,
        startIndex: prev.startIndex,
        endIndex: bar.index,
        direction
      };
    } else {
      fresh.direction = fresh.high > prev.high ? "up" : "down";
      out.push(fresh);
    }
  }
  return out;
}
function findFractals(merged, start = 1) {
  const out = [];
  for (let i = start; i < merged.length - 1; i++) {
    const [a, b, c] = [merged[i - 1], merged[i], merged[i + 1]];
    const top = b.high > a.high && b.high > c.high && b.low > a.low && b.low > c.low;
    const bottom = b.high < a.high && b.high < c.high && b.low < a.low && b.low < c.low;
    if (top || bottom) out.push({ ...top ? b.highPoint : b.lowPoint, type: top ? "top" : "bottom", mergedIndex: i, confirmedAt: c.startIndex });
  }
  return out;
}
function canFormPen(a, b, mode = "new") {
  if (a.type === b.type || b.index <= a.index) return false;
  if (mode === "old" ? b.mergedIndex - a.mergedIndex < 4 : b.mergedIndex - a.mergedIndex < 3 || b.index - a.index < 4) return false;
  return a.type === "bottom" ? b.price > a.price : b.price < a.price;
}
function buildPens(fractals, mode) {
  const pivots = [];
  const firstAccepted = [];
  for (const f of fractals) {
    const last = pivots[pivots.length - 1];
    if (!last) {
      pivots.push(f);
      firstAccepted.push(f.confirmedAt);
      continue;
    }
    if (f.type === last.type) {
      if (f.type === "top" ? f.price >= last.price : f.price <= last.price) pivots[pivots.length - 1] = f;
    } else if (canFormPen(last, f, mode)) {
      pivots.push(f);
      firstAccepted.push(f.confirmedAt);
    }
  }
  const strokes = [];
  for (let i = 1; i < pivots.length; i++) {
    const a = pivots[i - 1], b = pivots[i];
    const confirmed = i < pivots.length - 1;
    strokes.push({ from: { index: a.index, time: a.time, price: a.price }, to: { index: b.index, time: b.time, price: b.price }, direction: b.price > a.price ? "up" : "down", confirmed, confirmedAt: confirmed ? firstAccepted[i + 1] : b.confirmedAt });
  }
  return strokes;
}
function asFeature(line, i) {
  const up = line.to.price > line.from.price;
  return { ...bounds(line), highPoint: up ? line.to : line.from, lowPoint: up ? line.from : line.to, startStroke: i, endStroke: i };
}
function pushFeature(out, next, initial) {
  const last = out[out.length - 1];
  if (!last || !contains(last, next)) {
    out.push(next);
    return;
  }
  const before = out[out.length - 2];
  const direction = before ? last.high > before.high ? "up" : "down" : initial;
  const up = direction === "up";
  const takeHigh = up ? next.high >= last.high : next.high <= last.high;
  const takeLow = up ? next.low >= last.low : next.low <= last.low;
  out[out.length - 1] = {
    high: takeHigh ? next.high : last.high,
    low: takeLow ? next.low : last.low,
    highPoint: takeHigh ? next.highPoint : last.highPoint,
    lowPoint: takeLow ? next.lowPoint : last.lowPoint,
    startStroke: last.startStroke,
    endStroke: next.endStroke
  };
}
function isFeatureTurn(a, b, c, dir) {
  return dir === "up" ? b.high > a.high && b.high > c.high && b.low > a.low && b.low > c.low : b.high < a.high && b.high < c.high && b.low < a.low && b.low < c.low;
}
function reverseFeatureConfirm(lines, start, dir) {
  const fs = [];
  for (let j = start + 1; j < lines.length; j += 2) {
    pushFeature(fs, asFeature(lines[j], j), dir);
    if (fs.length >= 3 && isFeatureTurn(fs[fs.length - 3], fs[fs.length - 2], fs[fs.length - 1], dir)) return j;
  }
  return -1;
}
function buildSegments(strokes) {
  const lines = confirmedRuns(strokes)[0] ?? [];
  const out = [];
  const lineByStart = new Map(lines.map((line, index) => [line.from.index, index]));
  const reverseConfirmations = /* @__PURE__ */ new Map();
  let start = 0;
  let bootstrapping = true;
  let first;
  const developing = () => {
    const dir = lines[start].direction, remaining = lines.slice(start).filter((x) => x.direction === dir);
    if (!remaining.length) return;
    const extreme = remaining.reduce((a, b) => dir === "up" ? a.to.price >= b.to.price ? a : b : a.to.price <= b.to.price ? a : b);
    const from = lines[start].from;
    if (dir === "up" ? extreme.to.price <= from.price : extreme.to.price >= from.price) return;
    out.push({ from, to: extreme.to, direction: dir, confirmed: false, confirmedAt: lines[lines.length - 1].confirmedAt, priceRange: constituentRange(lines, start, lines.indexOf(extreme) + 1) });
  };
  while (bootstrapping || start + 2 < lines.length) {
    let consider = function(end, known) {
      if (next && (known > next.known || known === next.known && end >= next.end)) return;
      const to = lines[end].from.price;
      if (dir === "up" ? to <= from : to >= from) return;
      for (let k = start; k < end; k++) {
        const range = bounds(lines[k]);
        if (dir === "up" ? range.high > to || !out.length && range.low < from : range.low < to || !out.length && range.high > from) return;
      }
      next = { end, known };
    };
    if (bootstrapping && first && lines[start]?.to.index >= first.confirmedAt) {
      bootstrapping = false;
      start = first.start;
    }
    if (start + 2 >= lines.length) {
      bootstrapping = false;
      if (!first) {
        for (start = 0; start + 2 < lines.length; start++) {
          const initial = lines.slice(start, start + 3).map(bounds);
          if (Math.max(...initial.map((x) => x.low)) > Math.min(...initial.map((x) => x.high))) continue;
          const dir2 = lines[start].direction, from2 = lines[start].from.price;
          const remaining = lines.slice(start).filter((x) => x.direction === dir2);
          const extreme = remaining.reduce((a, b) => dir2 === "up" ? a.to.price >= b.to.price ? a : b : a.to.price <= b.to.price ? a : b);
          const extent = lines.slice(start).filter((x) => x.to.index <= extreme.to.index);
          if (!extent.every((x) => dir2 === "up" ? bounds(x).low >= from2 : bounds(x).high <= from2)) continue;
          developing();
          break;
        }
        break;
      }
      start = first.start;
    }
    const initial3 = lines.slice(start, start + 3).map(bounds);
    if (Math.max(...initial3.map((x) => x.low)) > Math.min(...initial3.map((x) => x.high))) {
      if (out.length) {
        developing();
        break;
      }
      start++;
      continue;
    }
    const dir = lines[start].direction;
    let next;
    const from = lines[start].from.price;
    const fs = [];
    for (let j = start + 1; j < lines.length; j += 2) {
      if (j >= start + 5 && (!next || j <= next.known)) {
        const first2 = lines[j - 2], third = lines[j], prior = bounds(lines[j - 4]);
        const strong = dir === "up" ? first2.to.price < prior.low && third.to.price < first2.to.price : first2.to.price > prior.high && third.to.price > first2.to.price;
        if (strong) {
          const a2 = bounds(first2), b2 = bounds(lines[j - 1]), c2 = bounds(third);
          if (Math.max(a2.low, b2.low, c2.low) <= Math.min(a2.high, b2.high, c2.high)) consider(j - 2, j);
        }
      }
      pushFeature(fs, asFeature(lines[j], j), dir);
      if (fs.length < 3) continue;
      const a = fs[fs.length - 3], b = fs[fs.length - 2], c = fs[fs.length - 1];
      if (next && b.startStroke > next.known) break;
      if (!isFeatureTurn(a, b, c, dir)) continue;
      const pivot = dir === "up" ? b.highPoint : b.lowPoint;
      const end = lineByStart.get(pivot.index);
      if (end === void 0 || end < start + 3 || (end - start) % 2 !== 1) continue;
      if (overlap(a, b)) consider(end, j);
      else {
        const reverseDir = dir === "up" ? "down" : "up";
        let known = reverseConfirmations.get(end);
        if (known === void 0) {
          known = reverseFeatureConfirm(lines, end, reverseDir);
          reverseConfirmations.set(end, known);
        }
        if (known < 0 || next && known > next.known) continue;
        const breached = lines.slice(end, known + 1).some((x) => dir === "up" ? Math.max(x.from.price, x.to.price) > pivot.price : Math.min(x.from.price, x.to.price) < pivot.price);
        if (!breached) consider(end, known);
      }
    }
    if (bootstrapping) {
      if (next) {
        const confirmedAt = Math.max(...lines.slice(start, next.known + 1).map((x) => x.confirmedAt));
        if (!first || confirmedAt < first.confirmedAt) first = { start, confirmedAt };
      }
      start++;
      continue;
    }
    if (next) {
      const from2 = lines[start].from, to = lines[next.end].from;
      const confirmedAt = Math.max(out.at(-1)?.confirmedAt ?? 0, ...lines.slice(start, next.known + 1).map((x) => x.confirmedAt));
      out.push({ from: from2, to, direction: dir, confirmed: true, confirmedAt, priceRange: constituentRange(lines, start, next.end) });
      start = next.end;
    } else {
      developing();
      break;
    }
  }
  return out;
}
function buildCenters(segments) {
  const centers = [], signals = [];
  for (const lines of confirmedRuns(segments)) {
    let i = 0;
    while (i + 2 < lines.length) {
      const group = lines.slice(i, i + 3).map(bounds);
      const low = Math.max(...group.map((x) => x.low)), high = Math.min(...group.map((x) => x.high));
      if (low >= high) {
        i++;
        continue;
      }
      let j = i + 3;
      while (j < lines.length && overlap({ low, high }, bounds(lines[j]))) j++;
      const broken = j < lines.length;
      centers.push({ startIndex: lines[i].from.index, endIndex: lines[j - 1].to.index, low, high, level: "\u7EBF\u6BB5\u4E2D\u67A2", status: broken ? "broken" : "active" });
      if (broken) {
        const retest = lines[j], b = bounds(retest);
        if (b.low > high && retest.direction === "down") signals.push({ ...retest.to, confirmedAt: retest.confirmedAt, label: "\u7C7B\u4E09\u4E70", side: "long", type: "third-buy-candidate", confirmed: false, reason: "\u5DF2\u786E\u8BA4\u7EBF\u6BB5\u5411\u4E0A\u79BB\u5F00\u540E\uFF0C\u53CD\u5411\u7EBF\u6BB5\u6574\u4F53\u9AD8\u4E8E\u4E2D\u67A2\u4E0A\u6CBF\uFF1B\u5C1A\u672A\u6838\u5B9E\u9012\u5F52\u6B21\u7EA7\u522B\u8D70\u52BF\uFF0C\u6807\u4E3A\u7C7B\u4E09\u4E70\u5019\u9009\u3002" });
        if (b.high < low && retest.direction === "up") signals.push({ ...retest.to, confirmedAt: retest.confirmedAt, label: "\u7C7B\u4E09\u5356", side: "short", type: "third-sell-candidate", confirmed: false, reason: "\u5DF2\u786E\u8BA4\u7EBF\u6BB5\u5411\u4E0B\u79BB\u5F00\u540E\uFF0C\u53CD\u5411\u7EBF\u6BB5\u6574\u4F53\u4F4E\u4E8E\u4E2D\u67A2\u4E0B\u6CBF\uFF1B\u5C1A\u672A\u6838\u5B9E\u9012\u5F52\u6B21\u7EA7\u522B\u8D70\u52BF\uFF0C\u6807\u4E3A\u7C7B\u4E09\u5356\u5019\u9009\u3002" });
        i = j;
      } else break;
    }
  }
  return { centers, signals };
}
export {
  buildCenters,
  buildSegments,
  canFormPen,
  mergeInclusions
};

// TradeLab wrapper. Publish geometry as known at the current close only.
export function snapshot(bars) {
  const fractals = findFractals(mergeInclusions(bars));
  const pens = buildPens(fractals, "new").filter(p => p.confirmed);
  const segments = buildSegments(pens).filter(s => s.confirmed);
  const center = buildCenters(segments).centers.at(-1);
  return {
    fractal: fractals.at(-1) ?? null,
    pen: pens.at(-1)?.direction ?? null,
    segment: segments.at(-1)?.direction ?? null,
    center: center?.status === "active" ? [center.low, center.high] : null
  };
}


// TradeLab incremental reader. Only the last merged bar can change during
// inclusion. The pivot immediately before it is evaluated provisionally so
// no future replacement can mutate a previously emitted observation.
export function* observeClosed(candles) {
  let last = null, accepted = null, candidate = null;
  let latest = null, structure = {pen: null, segment: null, center: null};
  const merged = [], pens = [];
  let index = 0, priorTime = -Infinity, firstClose;
  for (const candle of candles) {
    const {bars} = validClosed([candle]);
    const bar = bars[0];
    if (!bar || bar.time <= priorTime) throw Error("expected ordered closed bars");
    bar.index = index++;
    priorTime = bar.time;
    firstClose ??= bar.close;
    const length = merged.length;
    mergeIndexed([bar], merged, firstClose);
    if (merged.length > length && candidate) {
      // The previous right neighbour can no longer be amended.
      latest = candidate.fractal;
      if (accepted && candidate.accepted.type !== accepted.type) last = accepted;
      accepted = candidate.accepted;
      if (candidate.pen) {
        pens.push(candidate.pen);
        structure = candidate.structure;
      }
      candidate = null;
    }
    const f = merged.length < 3 ? null : findFractals(merged, merged.length - 2)[0];
    if (f) {
      let pen = null, next = accepted, output = structure;
      if (!accepted) {
        next = f;
      } else if (f.type === accepted.type) {
        if (f.type === "top" ? f.price >= accepted.price : f.price <= accepted.price) next = f;
      } else if (canFormPen(accepted, f)) {
        // The newly accepted pivot confirms the PREVIOUS pen, never the
        // developing one. The two fixed pivots suffice to rebuild that pen.
        if (last) {
          pen = buildPens([last, accepted, f], "new")[0];
          const segments = buildSegments([...pens, pen]).filter(s => s.confirmed);
          const center = buildCenters(segments).centers.at(-1);
          output = {
            pen: pen.direction,
            segment: segments.at(-1)?.direction ?? null,
            center: center?.status === "active" ? [center.low, center.high] : null,
          };
        }
        next = f;
      }
      candidate = {fractal: f, accepted: next, pen, structure: output};
    } else candidate = null;
    const current = candidate?.structure ?? structure;
    const fractal = candidate?.fractal ?? latest;
    yield {
      fractal: fractal ? {...fractal} : null,
      pen: current.pen,
      segment: current.segment,
      center: current.center ? [...current.center] : null,
    };
  }
}
