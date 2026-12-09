"""Keep cropped-ledger metrics separate from the official full-period report."""
from decimal import Decimal as D
from io import BytesIO



def ledger_metrics(rows):
    rows=tuple(D(str(v)) for v in rows)
    if any(not v.is_finite() for v in rows):
        raise ValueError("nonfinite trade P&L")
    n=len(rows)
    gross_profit=sum((v for v in rows if v>0),D(0))
    gross_loss=-sum((v for v in rows if v<0),D(0))
    return dict(closes=n,net=gross_profit-gross_loss,gross_profit=gross_profit,gross_loss=gross_loss,
                profit_factor=gross_profit/gross_loss if gross_loss else None,
                win_rate=sum(v>0 for v in rows)*D(100)/n if n else None,
                average_trade=(gross_profit-gross_loss)/n if n else None)


def close_equity_drawdown(equities, starting_equity):
    peak=D(str(starting_equity))
    maximum=D(0)
    for v in equities:
        v=D(str(v))
        if not v.is_finite():
            raise ValueError("nonfinite equity")
        peak=max(peak,v)
        maximum=max(maximum,peak-v)
    return maximum


def diagnostic(native, original_closes, original_state, workbook_bytes):
    """Compare matched-window ledgers and verify the full report independently."""
    from openpyxl import load_workbook
    wb=load_workbook(BytesIO(workbook_bytes),read_only=True,data_only=True)
    try:
        performance={r[0]:r[1:] for r in wb["Performance"].values}
        trade_analysis={r[0]:r[1:] for r in wb["Trades analysis"].values}
        risk={r[0]:r[1:] for r in wb["Risk-adjusted performance"].values}
        by_group={}
        end=original_state[-1]["time_close"]
        for i, group in enumerate(("all","long","short")):
            native_rows=[t for t in native if group=="all" or t.side==group]
            cropped=[t for t in native_rows if t.exit_ms<end]
            local=[t for t in original_closes if group=="all" or t["direction"]==group]
            aggregate=ledger_metrics(t.net_profit_displayed for t in native_rows)
            column=2*i
            workbook=dict(net=performance["Net profit"][column],gross_profit=performance["Gross profit"][column],
                          gross_loss=performance["Gross loss"][column],profit_factor=risk["Profit factor"][column],
                          win_rate=trade_analysis["Percent profitable"][column+1])
            # The List rounds each trade to cents; propagate that rounding
            # bound only to additive amounts, never to timestamps or sizes.
            tolerance=len(native_rows)*D(".005")+D(".005")
            full_diffs={k:aggregate[k]-D(str(workbook[k])) for k in workbook}
            within={k:abs(v)<=(tolerance if k in {"net","gross_profit","gross_loss"}
                       else D(".005") if k=="win_rate" else
                       (tolerance*(aggregate["gross_profit"]+aggregate["gross_loss"])/
                        (aggregate["gross_loss"]*(aggregate["gross_loss"]-tolerance))+D(".0005")))
                    for k,v in full_diffs.items()}
            by_group[group]=dict(full_report_display=workbook,full_native_list=aggregate,
                  full_list_vs_workbook_difference=full_diffs,within_display_rounding=within,
                  cropped_native_list=ledger_metrics(t.net_profit_displayed for t in cropped),
                  cropped_local_list=ledger_metrics(t["net_profit"] for t in local))
        return dict(groups=by_group,full_strategy_tester_max_drawdown_close=performance["Max drawdown (close-to-close)"][0],
                    full_strategy_tester_max_drawdown_intrabar=performance["Max drawdown (intrabar)"][0],
                    cropped_local_end_of_bar_equity_drawdown=close_equity_drawdown(
                        (x["post_fill"]["equity"] for x in original_state),10000),
                    scopes_equal=False)
    finally:
        wb.close()
