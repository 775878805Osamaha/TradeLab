"""Derive geometry from an official Binance closed OHLCV window and native mobile JPEG pair.

The diagnostic is bounded to coordinates on the pinned 1073×2048 inputs. It
does not infer DPR, volume, subpixel/partial core positions, or exact OHLC from
JPEG, and does not compare an app screenshot it did not receive.
"""
import hashlib
import json
import statistics
import sys
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
from PIL import Image


def ms(hour, minute):
    return int(datetime(2026,12,10,hour,minute,tzinfo=timezone.utc).timestamp()*1000)


TICKS = list(range(49400, 46599, -200))
PRICE_SEEDS = [217,325,435,543,652,762,870,980,1088,1197,1306,1415,1524,1633,1741]
TIME_SEEDS = [106,381,655]
T_LABELS = [ms(12,0),ms(15,0),ms(18,0)]


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def measure(path, dark, rows, matched_native=None):
    with Image.open(path) as im:
        if im.size != (1073,2048) or im.format != ('JPEG' if matched_native is None else 'PNG'):
            raise ValueError('Expected the pinned pair of 1073×2048 JPEG images')
        rgb = np.array(im.convert('RGB'), dtype=np.int16)
    r,g,b = np.moveaxis(rgb,2,0)
    bg = 0 if dark else 255
    neutral = (np.max(rgb,axis=2)-np.min(rgb,axis=2)<12)&(abs(g-bg)>=20)
    # Fixed top/margin regions explicitly exclude price bars, texts, and controls.
    v = neutral[190:500].sum(axis=0)
    h = neutral[:,790:835].sum(axis=1)
    locate = lambda profile, seed: int(seed-4+np.argmax(profile[seed-4:seed+5]))
    green = (g-r>=80)&(b-r>=40)
    red = (r-g>=100)&(r-b>=70)
    if matched_native is None:
        xs = [locate(v, seed) for seed in TIME_SEEDS]
        ys = [locate(h, seed) for seed in PRICE_SEEDS]
        if not all(v[x]>10 for x in xs) or not all(h[y]>2 for y in ys):
            raise ValueError('Expected true time and price grid marks')
        pred_x = np.poly1d(np.polyfit([(t-ms(12,0))/300000 for t in T_LABELS],xs,1))
        pred_y = np.poly1d(np.polyfit(TICKS,ys,1))
        current_line = locate(green[:,775:835].sum(axis=1),1210 if dark else 1217)
    else:
        xs, ys = matched_native['time_grid_x_px'], matched_native['price_grid_y_px']
        pred_x = np.poly1d([matched_native['x_spacing_px'],matched_native['x_zero_12utc']])
        pred_y = np.poly1d([matched_native['y_per_usdt_px'],matched_native['y_at_zero']])
        current_line = matched_native['current_price_line_y_px']
    pixels = []
    reasons = {}
    for t, o, high, low, close, *_ in rows:
        if not ms(11,15) <= t < ms(19,10):
            continue
        x = int(round(pred_x((t-ms(12,0))/300000)))
        o, high, low, close = map(float,(o,high,low,close))
        yh, yl = sorted(map(pred_y,(high,low)))
        bt, bb = sorted(map(pred_y,(o,close)))
        record = dict(bar_open_ms=t, predicted_center_x=x,
            predicted_wick=[round(yh,3),round(yl,3)], predicted_body=[round(bt,3),round(bb,3)])
        pixels.append(record)
        def reject(why):
            record['status'] = why
            reasons[why] = reasons.get(why,0)+1
        if close == o:
            reject('doji')
            continue
        if yh-4 <= current_line <= yl+4:
            reject('live_price_line_occlusion')
            continue
        if yl-yh < 4 or bb-bt<2:
            reject('subresolvable_range_or_body')
            continue
        direction = green if close>o else red
        # Time labels, not the expected OHLC y positions, select the center
        # columns; detect all runs in the entire declared candle raster band.
        l, rr = x-3,x+4
        hist = np.count_nonzero(direction[500:1450,x-1:x+2],axis=1)
        active = np.flatnonzero(hist>=1)+500
        runs = np.split(active,np.where(np.diff(active)>1)[0]+1)
        # Only a unique longest connected color trace is eligible.
        runs.sort(key=len,reverse=True)
        if len(runs[0])<3 or len(runs)>1 and len(runs[0])<=len(runs[1])+2:
            reject('ambiguous_core_trace')
            continue
        run = runs[0]
        first,last = int(run[0]),int(run[-1])
        # Neighboring bars can encroach across one-pixel slot borders. Body
        # width is reported only as a chroma-core count within the slot.
        widths = np.count_nonzero(direction[run,l:rr],axis=1)
        peak = int(np.max(widths))
        primary = np.flatnonzero(widths >= 4)
        strict = np.flatnonzero(widths >= max(4,peak-1))
        if (len(primary) and len(strict) and
                max(abs(primary[0]-strict[0]), abs(primary[-1]-strict[-1]))>2):
            reject('body_segmentation_threshold_sensitive')
            record['silhouette_y'] = [first,last]
            continue
        body = primary

        if peak<4 or len(body)==0 or np.any(np.diff(body)>1):
            reject('silhouette_or_ambiguous_body')
            record['silhouette_y'] = [first,last]
            continue
        top, bottom = int(run[body[0]]),int(run[body[-1]])
        def center_and_width(lo,hi):
            yy, xx = np.nonzero(direction[lo:hi+1,l:rr])
            if len(yy)==0:
                return None
            return [round(float(np.median(xx+l)),3),round(float(np.median(np.bincount(yy))),3)]
        # Relax thresholds only for an application-side diagnostic centered on
        # the identical observed candle; weak coverage is not a new endpoint
        # claim for original JPEG. Require adjacent directional coverage and
        # preserve strong-color body statistics unchanged.
        if matched_native is not None:
            weak = ((g-r>=50)&(b-r>=26)) if close>o else ((r-g>=60)&(r-b>=42))
            window = weak[:,x-1:x+2]
            low_sensitivity_top, low_sensitivity_bottom = first, last
            while low_sensitivity_top>500 and window[low_sensitivity_top-1].any():
                low_sensitivity_top-=1
            while low_sensitivity_bottom<1449 and window[low_sensitivity_bottom+1].any():
                low_sensitivity_bottom+=1
            record['weak_color_candidate_y'] = [low_sensitivity_top,low_sensitivity_bottom]
        record.update(status='measured', wick_color_core_y=[first,last], body_color_core_y=[top,bottom],
                      body_color_core_width_px=int(np.median(widths[body])),
                      body_color_core_center_px=center_and_width(top,bottom)[0],
                      upper_wick_center_and_width_px=center_and_width(first,top-1) if first<top else None,
                      lower_wick_center_and_width_px=center_and_width(bottom+1,last) if bottom<last else None)
        reasons['measured'] = reasons.get('measured',0)+1
    scope = 'JPEG thresholds/directional color cores only; volume and precise native OHLC not visible'
    return dict(theme='dark' if dark else 'light', sha256=sha(path), scope=scope,
                current_price_line_y_px=current_line, time_grid_x_px=xs, price_grid_y_px=ys,
                absolute_price_ticks=TICKS, x_spacing_px=float(pred_x[1]), y_per_usdt_px=float(pred_y[1]),
                x_zero_12utc=float(pred_x[0]), y_at_zero=float(pred_y[0]),
                coverage=reasons, rows=pixels)


def stats(values):
    return dict(count=len(values), median=statistics.median(values), maximum=max(values)) if values else dict(count=0)


def main(lf,df,data):
    rows=json.loads(data.read_text())
    if (len(rows) != 98 or not all(len(row)==12 and row[6]==row[0]+299999
            and row[0]==ms(11,0)+i*300000 for i,row in enumerate(rows))):
        raise ValueError('Expected the complete official 98-bar Binance Spot window')
    light=measure(lf,False,rows)
    dark=measure(df,True,rows)
    measured = lambda view: [row for row in view['rows'] if row['status']=='measured']
    for view in (light,dark):
        rounded = measured(view)
        view['actual_color_core_vs_price_grid_projection_abs_px'] = {
            part: [stats([abs(row[f'{part}_color_core_y'][i]-row[f'predicted_{part}'][i])
                          for row in rounded]) for i in range(2)] for part in ('wick','body')}
        view['actual_body_width_px'] = stats([row['body_color_core_width_px'] for row in rounded])
        view['actual_body_center_vs_time_grid_projection_abs_px'] = stats([
            abs(row['body_color_core_center_px']-row['predicted_center_x']) for row in rounded])
    a={row['bar_open_ms']:row for row in measured(light)}
    b={row['bar_open_ms']:row for row in measured(dark)}
    common=sorted(set(a)&set(b))
    comparison={part:[stats([abs(a[t][f'{part}_color_core_y'][i]-b[t][f'{part}_color_core_y'][i])
        for t in common]) for i in range(2)] for part in ('wick','body')}
    return dict(scope='Native mobile JPEG geometry + exchange OHLCV consistency only, not TradeLab parity or native OHLCV export',
        pair_symbol='BINANCE:BTCUSDT', pair_timeframe='5m', capture_dates_utc=['2026-12-10T19:11Z','2026-12-10T19:12Z'],
        kline_provider='Binance Spot official read-only kline connector',
        kline_count=len(rows), kline_sha256=sha(data), compared_closed_bars='2026-12-10 11:15–19:05 opens UTC',
        excluded='clipped leading slot; live 19:10 bar; current-price line and ambiguous or too-small cores',
        common_measurable=len(common), pair_vertical_core_endpoint_deltas_px=comparison, light=light,dark=dark)

if __name__=='__main__':
    print(json.dumps(main(*map(Path,sys.argv[1:])), indent=2))
