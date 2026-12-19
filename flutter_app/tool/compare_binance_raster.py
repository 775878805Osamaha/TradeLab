"""Native JPEG / independently rendered closed geometry QA. No parity verdict."""
import json
from pathlib import Path
import sys
from PIL import Image, ImageChops, ImageDraw
from binance_capture_check import main, measure, sha, stats

def paint_absolute_deltas(ref, candidate, rect):
    # This is a lossy-source color difference, not a PNG exactness score.
    return ImageChops.difference(ref.crop(rect), candidate.crop(rect))

def bytime(rows):
    return {row['bar_open_ms']:row for row in rows if row['status']=='measured'}

def single(reference, render):
    native = bytime(reference['rows'])
    draw = bytime(render['rows'])
    keys = sorted(set(native)&set(draw))
    diffs = []
    for t in keys:
        a,b=native[t],draw[t]
        diffs.append(dict(
            bar_open_ms=t, center=b['body_color_core_center_px']-a['body_color_core_center_px'],
            body_width=b['body_color_core_width_px']-a['body_color_core_width_px'],
            wick_top=b['wick_color_core_y'][0]-a['wick_color_core_y'][0],
            wick_bottom=b['wick_color_core_y'][1]-a['wick_color_core_y'][1],
            weak_wick_top_candidate_vs_native_core=b['weak_color_candidate_y'][0]-a['wick_color_core_y'][0],
            weak_wick_bottom_candidate_vs_native_core=b['weak_color_candidate_y'][1]-a['wick_color_core_y'][1],
            body_top=b['body_color_core_y'][0]-a['body_color_core_y'][0],
            body_bottom=b['body_color_core_y'][1]-a['body_color_core_y'][1]))
    return dict(measured_rows=len(keys), metrics={
        name:stats([abs(d[name]) for d in diffs]) for name in
        ('center','body_width','wick_top','wick_bottom','body_top','body_bottom')},
        weak_candidate_color_diagnostic={
            name:stats([abs(d[name]) for d in diffs]) for name in
            ('weak_wick_top_candidate_vs_native_core','weak_wick_bottom_candidate_vs_native_core')},
        measurements=diffs, row_cover=render['coverage'])

def compare(native_paths, data, directory, out):
    out.mkdir(mode=0o700)
    native = main(*native_paths,data)
    source=json.loads(data.read_text())
    reports={}
    # Omit account header, native banners, price labels, and the live candle.
    # Byte-for-byte native inputs remain separately held by the user.
    crop=(28,500,760,1450)
    for theme,path in zip(('light','dark'),native_paths):
        ref_img=Image.open(path).convert('RGB')
        ref = native[theme]
        ref_bars = bytime(ref["rows"])
        # Keep stamped JPEG out of artifacts; the native excerpt is diagnostic
        # and explicitly labeled as decoded JPEG, not source PNG.
        ref_img.crop(crop).save(out/f'{theme}-TradingView-decoded-JPEG-crop.png')
        this_theme={}
        all_out={}
        for kind in ('base','snap'):
            raster=directory/f'{theme}-{kind}.png'
            candidate=Image.open(raster).convert('RGB')
            rendered = measure(raster,theme=='dark',source,matched_native=ref)
            report=single(ref,rendered)
            this_theme[kind]=dict(candidate_sha256=sha(raster),**report)
            all_out[kind]=bytime(rendered['rows'])
            candidate.crop(crop).save(out/f'{theme}-TradeLab-{kind}-PNG-crop.png')
            diff=paint_absolute_deltas(ref_img, candidate, crop)
            yy=ref['current_price_line_y_px']-crop[1]
            # Price line is not a candle anomaly; mask the native dynamic line
            # explicitly. Gray can never be interpreted as a clean match.
            ImageDraw.Draw(diff).rectangle((0,yy-3,diff.width-1,yy+3),fill=(96,96,96))
            diff.save(out/f'{theme}-{kind}-JPEG-difference.png')
        shared = sorted(set(ref_bars) & set(all_out['base']) & set(all_out['snap']))
        previous={d['bar_open_ms']:d for d in this_theme['base']['measurements']}
        current={d['bar_open_ms']:d for d in this_theme['snap']['measurements']}
        this_theme['common_AB'] = dict(count=len(shared), metrics={
            field: dict(base=stats([abs(previous[t][field]) for t in shared]),
                        snap=stats([abs(current[t][field]) for t in shared]),
                        better=sum(abs(current[t][field])<abs(previous[t][field]) for t in shared),
                        worse=sum(abs(current[t][field])>abs(previous[t][field]) for t in shared))
            for field in ('center','body_width','wick_top','wick_bottom','body_top','body_bottom')})
        overlay=ref_img.crop(crop).copy()
        d=ImageDraw.Draw(overlay)
        for t in shared:
            rows = [ref_bars[t],all_out['base'][t],all_out['snap'][t]]
            for row,col in zip(rows, ('#39edfb','#ffdd00','#fe62fd')):
                x=row['body_color_core_center_px']-crop[0]
                for y in row['wick_color_core_y']:
                    d.line((x-2,y-crop[1],x+2,y-crop[1]), fill=col)
        overlay.save(out/f'{theme}-geometry-overlay.png')
        reports[theme]=this_theme
    record=dict(
        scope='Native TradingView mobile JPEG vs actual isolated Flutter PNG. Approximate closed-candle geometry, not native binary identity, motion, app axes or parity.',
        full_capture_dimensions=[1073,2048], declared_crop_box=crop, native_calibration=native, reports=reports,
        overlays={'TradingView':'#39edfb','TradeLab base':'#ffdd00','TradeLab snap':'#fe62fd'})
    (out/'receipt.json').write_text(json.dumps(record,indent=2))
    return record

if __name__=='__main__':
    light,dark,data,directory,out=map(Path,sys.argv[1:])
    r=compare((light,dark),data,directory,out)
    print(json.dumps({theme:details['common_AB'] for theme,details in r['reports'].items()},indent=2))
