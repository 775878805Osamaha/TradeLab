import hashlib,json,resource,statistics,struct,sys,time
from pine_runtime import Bar,PineRuntime
count=int(sys.argv[1]); lat=[]
src='//@version=6\nindicator("synthetic history-scale benchmark")\nplot(ta.ema(close,20))\nplot(close[3])'
k=time.perf_counter(); e=PineRuntime(src); compilation=time.perf_counter()-k
h=hashlib.sha256(); k=time.perf_counter()
for i in range(count):
    t=i*60000
    val=100+(i%11)/10
    b=Bar(t,t+60000,val,val+1,val-1,val,100)
    s=time.perf_counter_ns() if i%100==0 else None
    out=e.step(b)
    if s is not None: lat.append((time.perf_counter_ns()-s)/1e6)
    for _,n in out.plots: h.update(struct.pack('!d',float('nan') if n is None else n))
elapsed=time.perf_counter()-k
lat.sort()
print(json.dumps(dict(count=count,elapsed_s=round(elapsed,4),compile_ms=compilation*1000,ms_median=statistics.median(lat),ms_p95=lat[int(len(lat)*.95)],ms_p99=lat[int(len(lat)*.99)],samples=len(lat),peak_rss_kib=resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,digest=h.hexdigest(),scope='synthetic EMA and historical reference, one execution',system=sys.version.split()[0]),indent=2))
