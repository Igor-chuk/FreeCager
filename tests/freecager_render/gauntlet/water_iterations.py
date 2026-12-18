"""Count analytic wave evaluations and compare six-step water intersections (float32)."""
import json
import numpy as np

rng = np.random.default_rng(7450)
n = 200000
x, z, y, dx, dy, dz, phase, amplitude, wavelength = [
    rng.uniform(a, b, n).astype("f") for a, b in
    [(-20,20),(-20,20),(.01,5),(-1,1),(-1,-.00001),(-1,1),(-20,20),(0,1),(.4,32)]]
amplitude[:n//8] = 0
k = 6.28318530718/wavelength
m = amplitude*1.34+.00001
lo = np.maximum(.001,(m-y)/dy)
hi = np.minimum(1e6,(-m-y)/dy)

def evaluate(t):
    a, b = x+t*dx, z+t*dz
    u = k*(.8192319*a+.5734623*b)+phase
    v = k*1.63*(-.3713907*a+.9284767*b)-phase*1.37
    h = amplitude*(np.sin(u)+.32*np.sin(v))
    g = amplitude*k*(np.cos(u)*.8192319-.5216*np.cos(v)*.3713907)
    j = amplitude*k*(np.cos(u)*.5734623+.5216*np.cos(v)*.9284767)
    return y+t*dy-h, dy-(g*dx+j*dz), g, j

def solve(stop):
    t = np.clip(-y/dy,lo,hi)
    live = hi >= lo
    calls = int(live.sum())
    for i in range(6):
        calls += int(live.sum())
        f, df, _, _ = evaluate(t)
        live &= np.abs(df)>=.00001
        candidate = np.clip(t-f/np.where(live,df,1),lo,hi)
        if stop:
            live &= candidate!=t
        t = np.where(live,candidate,t)
    residual, _, gx, gz = evaluate(t)
    return np.stack((t,residual,gx,gz)), calls

a, before = solve(False)
b, after = solve(True)
assert a.dtype == np.float32 and np.array_equal(a,b) and after < before
print(json.dumps(dict(rays=n,original_calls=before,optimized_calls=after,
                      max_abs_change=float(np.abs(a-b).max()),physical_gpu=False)))
