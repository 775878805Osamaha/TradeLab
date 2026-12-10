"""Independent drawdown reconstruction for the pinned AHV10 historical profile.

TradingView uses a different sampling point for each metric. The intrabar
calculation here is deliberately limited to the evidenced strategy profile:
closed OHLC bars, zero fees/slippage, one position, all market entries on
close, and only audited protective/target fills and margin reductions.
No execution or broker state is changed.
"""
from collections import defaultdict
from decimal import Decimal as D

from ahv10_acceptance import require


def dh(x):
    value=D(str(x))
    require(value.is_finite(),"nonfinite intrabar drawdown input")
    return value


def marks(c):
    opening, high, low, close=map(dh,(c.open,c.high,c.low,c.close))
    require(low<=opening<=high and low<=close<=high,"invalid OHLC price path")
    path=[("high",high),("low",low)] if high-opening<=opening-low else [("low",low),("high",high)]
    return [("open",opening),*path,("close",close)], high-opening==opening-low


def compare_intrabar_drawdown(bars, receipt, *, starting_equity=10000, point_value=1):
    """Apply observed fills only, evaluating adverse ticks up to each exit.

    Uses the highest previously realized cash equity at trade entry and
    handles partial liquidations by marking the reduced size only afterward.
    This does not compare or expose the platform's inaccessible equity path.
    """
    cash=peak=dh(starting_equity)
    pv=dh(point_value)
    require(cash>0 and pv>0,"invalid equity or point value")
    exits=defaultdict(list)
    for leg in receipt["closes"]:
        require(leg["exit_reason"] in {"exit_stop","exit_limit","margin_call"} and dh(leg["fee"])==0,
                "intrabar field outside the verified zero-fee exit profile")
        exits[leg["entry_bar"]].append(leg)
    entries=[]
    native_exit_fills=[]
    for f in receipt["fills"]:
        require(dh(f["fee"])==0, "fee unsupported by this intrabar profile")
        if f["action"]=="entry":
            require(f["phase"]=="close" and f["side"] in {"buy","sell"}, "only market entries on close")
            entries.append(f)
        else:
            require(f["phase"] in {"open","intrabar"}, "unsupported exit phase")
            native_exit_fills.append(f)
    require(len(entries)==len(exits) and len(native_exit_fills)==len(receipt["closes"]) and entries,
            "incomplete or overlapping position lifecycle")
    phase_by_index={}
    for f,x in zip(native_exit_fills,receipt["closes"]):
        require((f["filled_bar"],f["action"],dh(f["price"]),dh(f["quantity"]))==
                (x["exit_bar"],x["exit_reason"],dh(x["exit_price"]),dh(x["quantity"])),
                "exit ledger and observed fill disagree")
        phase_by_index[id(x)]=f["phase"]
    margin_nodes={(e["time"],dh(e["price"])):e["detail"]["node"] for e in receipt["margin"]}
    require(len(margin_nodes)==len(receipt["margin"])==
            sum(x["exit_reason"]=="margin_call" for x in receipt["closes"]),
            "missing audited margin node or ambiguous same-price liquidation")
    maximum=D(0)
    argmax=None
    last_bar=-1
    tick_count=0
    used_margins=set()
    for f in entries:
        entry=f["filled_bar"]
        legs=exits.pop(entry,())
        require(bool(legs),"entry has no closed legs")
        require(last_bar<=entry<legs[-1]["exit_bar"]<len(bars) and
                all(entry<x["exit_bar"]<=legs[-1]["exit_bar"] for x in legs),
                "simultaneous positions or exits on entry candle not supported")
        total_qty=qty=dh(f["quantity"])
        price=dh(f["price"])
        sign=1 if f["side"]=="buy" else -1
        direction="long" if sign==1 else "short"
        require(qty>0 and all(x["direction"]==direction and dh(x["entry_price"])==price for x in legs),
                "nonpositive quantity, direction or opening price differs")
        require(price == dh(bars[entry].close), "entry market slippage outside verified profile")
        before_peak=peak
        by_bar=defaultdict(list)
        for x in legs:
            q=dh(x["quantity"])
            require(q>0 and dh(x["net_profit"])==q*sign*(dh(x["exit_price"])-price)*pv,
                    "leg net P&L outside zero-fee profile")
            by_bar[x["exit_bar"]].append(x)
        require(sum(dh(x["quantity"]) for x in legs)==total_qty,"position closed with different total quantity")
        last_bar=legs[-1]["exit_bar"]
        def sample(mark, index, node, phase):
            nonlocal maximum,argmax,tick_count
            tick_count+=1
            dd=before_peak-cash-sign*qty*(mark-price)*pv
            if dd>maximum:
                maximum=dd
                argmax={"entry_bar":entry,"bar":index,"time":bars[index].time,
                         "node":node,"sample_phase":phase,"price":mark,
                         "previous_peak":before_peak,"realized_cash":cash,"open_quantity":qty}
        for i in range(entry,last_bar+1):
            path,tied=marks(bars[i])
            if i==entry:
                path=path[-1:]
            crossed=list(by_bar.pop(i,[]))
            # Equal-distance extrema can change ordering when executing at one
            # of them. The pinned profile has no such exit bar; fail closed.
            require(not tied or not crossed,"equidistant extrema with fill are not evidenced")
            past=None
            for node,mark in path:
                while crossed:
                    x=crossed[0]
                    fill,reason=dh(x["exit_price"]),x["exit_reason"]
                    if reason=="margin_call":
                        key=(bars[i].time,fill)
                        require(key in margin_nodes,"margin exit missing an audited price node")
                        hit=margin_nodes[key]==node
                        if hit:
                            require(fill==mark and key not in used_margins,"bad or duplicate margin price node")
                            used_margins.add(key)
                    elif past is None:
                        # On an official opening gap the executable price is
                        # opening, not the skipped pending limit/stop level.
                        hit=phase_by_index[id(x)]=="open" and fill==mark
                    else:
                        travel=-sign if reason=="exit_stop" else sign
                        hit=phase_by_index[id(x)]=="intrabar" and (past<fill<=mark if travel==1 else mark<=fill<past)
                    if not hit:
                        break
                    sample(fill,i,node,"at_fill")
                    qty-=dh(x["quantity"])
                    require(qty>=0,"exit quantity exceeds position")
                    cash+=dh(x["net_profit"])
                    peak=max(peak,cash)
                    crossed.pop(0)
                if qty:
                    sample(mark,i,node,"adverse_mark")
                past=mark
            require(not crossed,"observed exit does not fit the natural OHLC order path")
        require(qty==0 and not by_bar,"position remains open after last exit")
    require(not exits and used_margins==set(margin_nodes),"unpaired closed leg or margin snapshot")
    native=dh(receipt["strategy_tester_summary"]["full_strategy_tester_max_drawdown_intrabar"])
    return {"method":"prior_closed_equity_peak_and_open_contracts_on_clipped_ohlc_path",
            "local":maximum,"native_workbook":native,"difference":maximum-native,
            "match_within_display":abs(maximum-native)<=D(".005"),"positions":len(entries),
            "samples":tick_count,"maximum_at":argmax,"native_tick_path_observed":False}
