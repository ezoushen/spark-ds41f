#!/usr/bin/env bash
set -euo pipefail
cd ~/projects/spark-ds41f
hostname; date -Is
cmp config/ds41f-1214-ring.local.json "${1:-gx10/ds41f-1214-ring.json}"
sha256sum config/ds41f-1214-ring.local.json
python3 - <<'PY'
import json,subprocess
d=json.loads(subprocess.check_output(['docker','inspect','spark-ds41f']))[0]
assert d['Config']['Image']=='spark-ds41f:1214'
print(d['Image'])
assert d['State']['Running'] and d['RestartCount']==0
profile=json.load(open('config/ds41f-1214-ring.local.json'))
g=profile['set']['glp']
env=dict(k.split('=',1) for k in d['Config']['Env'])
if middleware:=profile.get('add_serve_options',{}).get('--middleware'):
    assert d['Args'][d['Args'].index('--middleware')+1]==middleware
    for key in ('PYTHONPATH','LLM_MEDIA_BRIDGE_FACTORY','ASR_PRESET'):
        assert env[key]==profile['set']['environment'][key]
    media,=[m for m in d['Mounts'] if m['Destination']=='/opt/mediaware']
    assert not media['RW']
    print(middleware,env['LLM_MEDIA_BRIDGE_FACTORY'],env['ASR_PRESET'],'read-only')
assert float(env['WEIGHTLESS_STEER_ALPHA'])==g['alpha'] and env['WEIGHTLESS_STEER_MODEL']==g['served_model_name']
assert json.loads(env['WEIGHTLESS_STEER_GENERATION_DEFAULTS'])==g['generation_defaults']
mount,=[m for m in d['Mounts'] if m['Destination']=='/glp/vector.gguf']
assert g['revision'] in mount['Source'] and not mount['RW']
assert subprocess.check_output(['docker','exec','spark-ds41f','sha256sum','/glp/vector.gguf']).decode().startswith(g['sha256'])
print(d['State']['StartedAt'],g['repo'],g['alpha'],g['sha256'],'0 restarts')
PY
systemctl is-active spark-ds41f-memguard.service
docker logs --timestamps spark-ds41f 2>&1 |grep -E 'GLP steering on|GLP file /glp/vector.gguf:|Application startup complete|Engram packed rows layer='|cut -c1-250
echo "errors=$(docker logs spark-ds41f 2>&1 | grep -Ec 'Traceback|ERROR |CUDA error|corruption detected' || true)"
echo CHECKED
