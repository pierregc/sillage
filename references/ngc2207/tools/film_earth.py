"""film_earth.py <take>: the Earth key at the judge's moment, from the view <take>/row.json holds -> flights/earth.flight.json"""
import json,math,sys
import numpy as np
S=sys.argv[1]; r=json.load(open(S+'/row.json')); v=r['view']; myr=r['myr']
roll=math.radians(v['roll']); U=np.array([-math.sin(roll),math.cos(roll),0]); R=np.array([math.cos(roll),math.sin(roll),0])
A=2983/6353; w=v['kpcPerWidth']; aim=(.5-v['origin'][0])*w*R-(A/2-v['origin'][1])*w*U
fov=.02; D=w*A/2/math.tan(fov/2); f=lambda x:[round(float(a),4) for a in x]
k=dict(at=0,myr=myr,eye=f(aim+[0,0,D]),aim=f(aim),fov=fov,up=f(U))
import os; os.makedirs(S+'/flights',exist_ok=True)
json.dump(dict(version=1,keys=[k,dict(k,at=1)]),open(S+'/flights/earth.flight.json','w'),indent=1); print(k)
