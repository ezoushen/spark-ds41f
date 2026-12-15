import json,sys,pathlib
def read(arm):return [json.loads(x) for x in pathlib.Path(arm+'-cases.jsonl').read_text().splitlines()]
for arm in sys.argv[1:]:
 data=read(arm)
 assert len(data)==30
 for name,batch in [('stock',data[:15]),('weightless',data[15:])]:
  print(arm,name,'pass',sum(r['ok'] for r in batch),'of',len(batch),'fail',[r['test'] for r in batch if not r['ok']])
 print('stock identical to original',data[:15]==read('original')[:15])
 print('differing low reasoning hashes',sum(a['reasoning_digest']!=b['reasoning_digest'] for a,b in zip(data[:15],data[15:])))
