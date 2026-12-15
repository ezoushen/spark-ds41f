"""Small, fixed tests using synthetic data. No external tools are executed."""
import urllib.request as u, json, sys, hashlib
base='http://127.0.0.1:8000/v1/chat/completions'
def tool(name,desc,key):
 return dict(type="function",function=dict(name=name,description=desc,parameters=dict(type="object",properties={key:dict(type="string")},required=[key],additionalProperties=False)))
tools=[tool('inventory','Find units in stock for a product SKU.','sku'),tool('forecast','Find weather for a city by name.','city'),tool('order_status','Find shipping status by order number.','order')]
tests=[]
for i,(kind,desc,key,a,b) in enumerate([('inventory','units in stock for SKU','sku','ARC-052','TEA-011'),('forecast','weather for','city','Kaohsiung','Zurich'),('order_status','delivery status of order','order','00876','44019')]):
 tests+=[('single'+str(i),'Check the '+desc+' '+a+' using a tool.',[(kind,{key:a})]),('parallel'+str(i),'Check the '+desc+' '+a+' and '+b+'. Issue both calls in parallel.',[(kind,{key:a}),(kind,{key:b})])]
tests += [('plain0','What is 37 times 9? Reply with digits only.','333'),('plain1','Write the word orchid in uppercase, no other text.','ORCHID'),('plain2','翻譯「星期三」成英文，只輸出一個英文單字。','Wednesday')]
tests += [('json0','Output a JSON object only. Map city to Taipei and seats to the integer 17.',dict(city='Taipei',seats=17)),('json1','Output just a JSON object with a key named ids, whose value is the array of the following product codes, in order: TX-08, GT-4.',dict(ids=['TX-08','GT-4'])),('json2','只回傳 JSON 物件，欄位 count 是數字 9，欄位 ready 是布林值 true。',dict(count=9,ready=True))]
for i,(sku,count) in enumerate([('TAB-6',29),('FOX-2',120),('BAG-5',8)]):
 tests.append(('followup'+str(i),[dict(role='user',content=f'How many units of {sku} are available? Reply only with digits after using inventory.'),dict(role='assistant',content='',tool_calls=[dict(id='call_abc',type='function',function=dict(name='inventory',arguments=json.dumps(dict(sku=sku))))]),dict(role='tool',tool_call_id='call_abc',content=json.dumps(dict(sku=sku,available=count)))],str(count)))
for alias in ['', '-weightless']:
 model='deepseek-v4.1-flash'+alias
 for name,q,expected in tests:
  effort='low' if name.endswith('2') else 'none'
  req=dict(model=model,messages=q if isinstance(q,list) else [dict(role='user',content=q)],tools=tools,parallel_tool_calls=True,tool_choice='auto',temperature=0,reasoning_effort=effort,max_tokens=768)
  with u.urlopen(u.Request(base,data=json.dumps(req).encode(),headers={'Content-Type':'application/json'}),timeout=90) as resp: data=json.load(resp)
  assert data['model']==model
  c=data['choices'][0];m=c['message']; calls=m.get('tool_calls') or [];out=(m.get('content') or '').strip()
  try:
   if isinstance(expected,list):
    got=[(v['function']['name'],json.loads(v['function']['arguments'])) for v in calls]
    ok=c['finish_reason']=='tool_calls' and len(set(v.get('id') for v in calls))==len(expected) and sorted(got,key=str)==sorted(expected,key=str)
   else:
    got=json.loads(out) if isinstance(expected,dict) else out
    ok=c['finish_reason']=='stop' and not calls and got==expected
  except (ValueError,KeyError,TypeError):ok=False
  print(json.dumps(dict(model=model,test=name,effort=effort,ok=ok,finish=c['finish_reason'],tokens=data['usage']['completion_tokens'],answer=out[:80],reasoning_digest=hashlib.sha256((m.get('reasoning') or m.get('reasoning_content') or '').encode()).hexdigest()[:16])),flush=True)
