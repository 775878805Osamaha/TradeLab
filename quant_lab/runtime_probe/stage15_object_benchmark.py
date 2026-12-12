"""Reproduce the synthetic stable-topology object journal witness."""
import json, hashlib, resource, sys, time, statistics
from pine_runtime import PineRuntime, Bar
vm=PineRuntime("""//@version=6
indicator("ledger benchmark")
type Node
    float seconds
    float first
    float next
var array<Node> bank=array.new<Node>()
if barstate.isfirst
    for idx=0 to 2999
        bank.push(Node.new(1,idx,idx+1))
Node first=bank.first()
first.seconds += close
plot(first.seconds + bank.last().first)
""", object_mutation_journal=sys.argv[1]=='journal', statement_budget=100000)
vm.measure_operations=True
n=240
wall=time.perf_counter()
steps=[]
snapshot=[]
result=[]
reused=0
for i in range(n):
    start=time.perf_counter()
    v=vm.step(Bar(i*60_000,(i+1)*60_000,10,10,10,10,3))
    duration=(time.perf_counter()-start)*1000
    stats=vm.last_operation_counts
    if i > 0:
        steps.append(duration)
        snapshot.append(stats['root_snapshot_seconds']*1000)
    reused+=stats.get('journal_reused_graph_validation', 0)
    result.append(v.plots)
sorted_steps=sorted(steps)
print(json.dumps(dict(mode=sys.argv[1], bars=n, wall_seconds=time.perf_counter()-wall,
    cells=stats['persistent_graph_cells'], references=stats['persistent_graph_references'],
    median_ms=statistics.median(steps), p95_ms=sorted_steps[int(.95*(len(steps)-1))],
    p99_ms=sorted_steps[int(.99*(len(steps)-1))],
    snapshot_median_ms=statistics.median(snapshot), reused_graph_bars=reused,
    peak_rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
    digest=hashlib.sha256(json.dumps(result).encode()).hexdigest())))
