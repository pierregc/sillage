"""film_overlay.py <film.shots.json> <out>: the words of the film, at the seconds of its shots."""
import json,sys
s=json.load(open(sys.argv[1])); H=s['freeze']; a,b=s['turn']; g=s['again']; w=s['wide']
peri=H*(121-s['open_myr'])/(s['freeze_myr']-s['open_myr'])
cues=[(max(1,peri-4),5.5,'The past','IC 2163 sweeps past NGC 2207'),
 (a+1.5,5,'The same instant, from other sides','time is stopped, only the camera moves'),
 (s['clusters'][0]-1.5,5.5,'Young star clusters','born in the arm during the collision'),
 (g+1.5,6,'What could come next','a prediction of the simulation, not an observation'),
 (g+(w-g)*.72,5,'The two galaxies merge',None),
 (w+3,6,'One galaxy is left, with its tails and scattered stars',"colours drawn after Webb's and Hubble's bands")]
o={'cues':[dict(at=round(t,1),seconds=n,text=x,**({'subtitle':y} if y else {})) for t,n,x,y in cues],'clock':{'zero':s['freeze_myr'],'atZero':'today','corner':'top-right'}}
json.dump(o,open(sys.argv[2],'w'),indent=1)
