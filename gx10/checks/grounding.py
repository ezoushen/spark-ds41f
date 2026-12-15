"""Probe the 1214 assistant grounding tokens through the serving API."""
import json, urllib.request as u, urllib.error, sys
base='http://127.0.0.1:8000'
tags=['polygon','/polygon','point','/point','box','/box','ref','/ref']
s=' '.join('<｜'+t+'｜>' for t in tags)
for name in ['deepseek-v4.1-flash','deepseek-v4.1-flash-weightless']:
 for role in ['user','assistant','tool-arguments']:
  msgs=[dict(role='user',content=s if role=='user' else 'Identify the items.')]
  if role=='assistant': msgs+=[dict(role='assistant',content=s),dict(role='user',content='Done.')]
  if role=='tool-arguments':
   msgs+=[dict(role='assistant',content='',tool_calls=[dict(id='call_1',type='function',function=dict(name='record',arguments=json.dumps({'label':s},ensure_ascii=False)))]),dict(role='tool',tool_call_id='call_1',content='ok')]
  req=u.Request(base+'/tokenize',data=json.dumps({'model':name,'messages':msgs}).encode(),headers={'Content-Type':'application/json'})
  try:
   with u.urlopen(req,timeout=20) as r: data=json.load(r)
  except urllib.error.HTTPError as e:
   print(name,role,e.code,e.read(180));sys.exit(1)
  ids=[x for x in data['tokens'] if 129271<=x<=129278]
  ok=not ids if role=='user' else sorted(ids)==list(range(129271,129279))
  print(name,role,ids,'pass',ok)
  if len(sys.argv)>1 and not ok: sys.exit(1)
