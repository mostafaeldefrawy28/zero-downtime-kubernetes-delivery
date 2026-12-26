from pathlib import Path
from collections import Counter
from statistics import mean
import math,json
root=Path(__file__).resolve().parent
def read(name):
    return [json.loads(line) for line in (root/name).read_text().splitlines()]
requests=read('requests.ndjson')
events=read('load-events.ndjson')
times=[e['started_ms'] for e in events]
assert sorted(times)==times and len(events)==10
def report(name,rows):
    latencies=sorted(r['duration_ms'] for r in rows)
    def percentile(q):return latencies[math.ceil(q*len(latencies))-1]
    injected=sum(r['status']==500 and r['version']=='v2-bad' for r in rows)
    other=sum(r['status']!=200 for r in rows)-injected
    print(f'| {name} | {len(rows)} | {injected} | {other} | {mean(latencies):.2f} | {percentile(.95):.2f} | {percentile(.99):.2f} |')
labels=['Baseline','Deploy healthy candidate','Healthy 50/50','Promote','After promotion','Deploy failing candidate','Failing 50/50','Abort and route recovery','Stable route after abort','Restore desired version','After restoration']
for i,(start,end) in enumerate(zip([0]+times,times+[float('inf')])):
    rows=[r for r in requests if start<=r['started_ms']<end]
    assert rows
    report(labels[i],rows)
report('Total',requests)
print(Counter((r['status'],r['version']) for r in requests))
print('Maximum start gap ms:',max(b-a for a,b in zip(sorted(r['started_ms'] for r in requests),sorted(r['started_ms'] for r in requests)[1:])))
