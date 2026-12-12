"""Independent check: how the particles actually move on the picture between two stored frames."""
import json, math, struct, sys
import numpy as np
s = sys.argv[1]; m = json.load(open(f"{s}/match/ngc2207.json")); v = m["view"]
p = f"{s}/take.sillage"; f = open(p, "rb"); f.read(16); L = struct.unpack("<Q", f.read(8))[0]; h = json.loads(f.read(L)); f.close()
n, F = h["particleCount"], h["frameCount"]; off = 24 + L
gal = np.fromfile(p, np.uint32, n, offset=off + 6*4*n); off += 28*n
fr = np.fromfile(p, np.float32, 8*F, offset=off).reshape(F, 8); off += 32*F
c1 = np.fromfile(p, np.float32, 3*F, offset=off).reshape(F, 3); off += 12*F + 32*F
i = int(np.argmin(abs(fr[:, 0]*4.71 - m["megayears"])))
def pos(k):
    q = np.fromfile(p, np.uint64, n, offset=off + 8*n*k)
    g = np.stack([(q >> (21*a)) & 0x1FFFFF for a in range(3)], 1).astype(float)/(2**21 - 1)
    return fr[k, 1:4] + g*fr[k, 4]
e, a, r = (math.radians(v[x]) for x in ("elevation", "azimuth", "roll"))
X = np.array([math.cos(a), math.sin(a), 0]); Y = np.array([math.sin(a)*math.sin(e), -math.cos(a)*math.sin(e), -math.cos(e)])
def scr(P): x, y = P@X, P@Y; return np.stack([math.cos(r)*x - math.sin(r)*y, -(math.sin(r)*x + math.cos(r)*y)], 1)  # y up
A, B = pos(i), pos(i+1)
for g in (0, 1):
    ca, cb = (fr[i, 5:8], fr[i+1, 5:8]) if g == 0 else (c1[i], c1[i+1])
    k = gal == g; a0, b0 = scr(A[k]-ca), scr(B[k]-cb); R = np.hypot(*a0.T); w = (R > 1.5) & (R < 5)
    d = np.arctan2(a0[w,0]*b0[w,1]-a0[w,1]*b0[w,0], (a0[w]*b0[w]).sum(1))
    print(["NGC 2207", "IC 2163"][g], f"median turn {math.degrees(np.median(d)):+.1f} deg in {(fr[i+1,0]-fr[i,0])*4.71:.1f} Myr, {100*(d>0).mean():.0f} % counter-clockwise, {w.sum()} particles, median radius {np.median(R):.1f} kpc")
