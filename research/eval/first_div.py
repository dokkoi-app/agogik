import json, subprocess, io, mido, sys, os
from prepare_asap import tempo_map_seconds_to_quarters
d=sys.argv[1]
mb=open(os.path.join(d,'score.mid'),'rb').read(); conv=tempo_map_seconds_to_quarters(mb)
m=mido.MidiFile(file=io.BytesIO(mb)); t=0; ref=[]
for msg in m:
    t+=msg.time
    if msg.type=='note_on' and msg.velocity>0: ref.append(round(conv(t),2))
out=json.loads(subprocess.run([os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'AgogikCore/.build/release/agogik'),'grid','--score',os.path.join(d,'score.musicxml')],capture_output=True,text=True).stdout)
ours=sorted(set(round(q,2) for q in out['onsets'])); ref=sorted(set(ref))
import bisect
bl=[x['position'] for x in out['beats']]
def lab(q):
    i=max(0,bisect.bisect_right(bl,q)-1); return out['beats'][i]['label']
for i,(a,b) in enumerate(zip(ours,ref)):
    if abs(a-b)>0.02:
        print('first divergence at index',i,'ours',ours[i-2:i+4],'ref',ref[i-2:i+4],'label',lab(a)); break
