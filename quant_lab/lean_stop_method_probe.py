"""Emit a synthetic offline C# probe containing pinned LEAN method bodies.

Use official Apache-2.0 source at the recorded commit. This tests methods
with explicit fixtures, not a complete LEAN runtime.
"""
import argparse
from hashlib import sha256
from pathlib import Path

p=argparse.ArgumentParser(description=__doc__)
p.add_argument("source_directory",type=Path)
p.add_argument("output_cs",type=Path)
args=p.parse_args()
HASHES={'FillModel.cs': 'b610740ca79460c46db52146aff5f23d183868cd6f638c2983a823132d73aa50', 'EquityFillModel.cs': '2c968fa28f6ece5254076918939e79ce9003be5debbfc8d3f9d52f40279b7f65'}

def method(file, signature):
    raw=(args.source_directory/file).read_bytes()
    if sha256(raw).hexdigest()!=HASHES[file]:
        raise ValueError("source differs from the frozen LEAN commit")
    s=raw.decode("utf-8")
    start=s.index(signature)
    body=s.index('{',start)
    depth=1
    i=body
    while depth:
        i+=1
        if s[i]=='{': depth+=1
        elif s[i]=='}': depth-=1
    return s[start:i+1]
base=method('FillModel.cs','public virtual OrderEvent StopMarketFill')
equity=method('EquityFillModel.cs','public override OrderEvent StopMarketFill')
args.output_cs.write_text('''// Fixtures only; LEAN method bodies retained from Apache-2.0 source.
// Copyright QuantConnect Corporation; see upstream source/license.

enum OrderStatus { None, Canceled, Filled }
enum OrderDirection { Sell, Buy }
record StopMarketOrder(DateTime Time, decimal StopPrice, decimal Quantity, OrderDirection Direction, OrderStatus Status = OrderStatus.None);
record OrderEvent(StopMarketOrder Order, DateTime Time, decimal Fee)
{
    public OrderStatus Status;
    public decimal FillPrice, FillQuantity;
    public string Message;
}
class OrderFee { public const decimal Zero=0; }
record FixtureBar(DateTime EndTime, decimal Low, decimal High, decimal Current, decimal Open);
class FixtureSlippage { public decimal Slip; public decimal GetSlippageApproximation(Security s, StopMarketOrder o) => Slip; }
class FixtureExchange { public int TimeZone=0; }
class Security
{
    public DateTime LocalTime;
    public FixtureExchange Exchange=new();
    public FixtureSlippage SlippageModel=new();
    public FixtureBar Bar;
    public bool Open=true;
}
static class FixtureExtensions { public static DateTime ConvertToUtc(this DateTime t, int zone) => t; }
static class Messages
{
    public static class EquityFillModel { public static string FilledWithOpenDueToUnfavorableGap(Security s, FixtureBar b) => "fixture-gap"; }
}
class FillModel
{
    protected FixtureBar GetPricesCheckingPythonWrapper(Security a, OrderDirection d) => a.Bar;
    protected bool IsExchangeOpen(Security a,bool extended) => a.Open;
    BASE
}
class ImmediateFillModel : FillModel {}
class EquityFillModel : FillModel
{
    private FixtureBar GetBestEffortTradeBar(Security a, DateTime t) => a.Bar.EndTime>t ? a.Bar : null;
    EQUITY
}
static class Program
{
    static void AssertFill(string label, FillModel model, Security s, StopMarketOrder order, decimal price, decimal qty)
    {
        var x=model.StopMarketFill(s,order);
        if (x.FillPrice!=price || x.FillQuantity!=qty || x.Status!=(qty!=0?OrderStatus.Filled:OrderStatus.None))
            throw new Exception($"FAILED {label}: {x.Status} {x.FillPrice} {x.FillQuantity}");
        Console.WriteLine($"PASS {label}: {x.Status} {x.FillPrice} {x.FillQuantity}");
    }
    static void Main()
    {
        var t=new DateTime(2025,1,1,1,0,0,DateTimeKind.Utc);
        var s=new Security{LocalTime=t,Bar=new(t,88,94,92,90)};
        var order=new StopMarketOrder(t.AddSeconds(-1),95,-3,OrderDirection.Sell);
        var immediate=new ImmediateFillModel();
        var equity=new EquityFillModel();
        s.SlippageModel.Slip=.5m;
        AssertFill("immediate adverse gap with slip, full size",immediate,s,order,91.5m,-3);
        AssertFill("equity adverse gap with slip, full size",equity,s,order,89.5m,-3);
        s.SlippageModel.Slip=0m;
        AssertFill("immediate adverse gap without slip",immediate,s,order,92m,-3);
        AssertFill("equity adverse gap without slip",equity,s,order,90m,-3);
        s.Bar=new(t,95,98,96,97);
        AssertFill("immediate exact touch not filled",immediate,s,order,0m,0m);
        AssertFill("equity exact touch filled",equity,s,order,95m,-3);
        s.Bar=new(t,88,94,92,90);
        AssertFill("immediate stale not filled",immediate,s,order with {Time=t},0m,0m);
        AssertFill("equity stale not filled",equity,s,order with {Time=t},0m,0m);
    }
}
'''.replace('BASE',base).replace('EQUITY',equity))
