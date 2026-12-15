"""Exercise both aliases with the upstream vision fixture and parallel tool calls."""
from pathlib import Path
import json,base64,sys,urllib.request as u
base='http://127.0.0.1:8000/v1/'
rev=sys.argv[1]
models=json.load(u.urlopen(base+'models',timeout=8))['data']
assert {r['id'] for r in models}=={'deepseek-v4.1-flash','deepseek-v4.1-flash-weightless'}
for r in models:
 print(r['id'],r['root'],r['max_model_len'],flush=True)
 assert r['root'].endswith('/'+rev) and r['max_model_len']==1048576
def request(content,**extra):
 payload=dict(model=r['id'],messages=[dict(role='user',content=content)],reasoning_effort='low',temperature=0,max_tokens=768,**extra)
 req=u.Request(base+'chat/completions',data=json.dumps(payload).encode(),headers={'Content-Type':'application/json'})
 d=json.load(u.urlopen(req,timeout=180))
 assert d['model']==r['id']
 return d['choices'][0]
tool={'type':'function','function':{'name':'lookup_station','description':'Look up a station by its code.', 'parameters':{'type':'object','properties':{'code':{'type':'string'}},'required':['code']}}}
img='data:image/png;base64,'+base64.b64encode((Path(__file__).resolve().parents[2]/'experiments/2026-09-25-vision/fixtures/card.png').read_bytes()).decode()
for r in models:
 c=request('Look up both stations TPE and KHH using the available tool. Make two parallel calls, one per code. No prose.',tools=[tool],tool_choice='auto',parallel_tool_calls=True)
 calls=c['message'].get('tool_calls') or []
 actual=sorted((x['function']['name'],json.loads(x['function']['arguments'])['code']) for x in calls)
 print(r['id'],'tool calls',c['finish_reason'],actual,flush=True)
 assert c['finish_reason']=='tool_calls' and actual==[('lookup_station','KHH'),('lookup_station','TPE')] and len({x['id'] for x in calls})==2
 c=request([{'type':'image_url','image_url':{'url':img}},{'type':'text','text':'Read the four large numbers on the cards in the first row, left to right. Output only the four values as shown, separated by spaces. Preserve k or K suffixes.'}])
 ans=(c['message'].get('content') or '').strip()
 print(r['id'],'vision',c['finish_reason'],ans[:90],flush=True)
 assert c['finish_reason']=='stop' and ans.lower().split()==['41.6','173','4.1k','933k']
