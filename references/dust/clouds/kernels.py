"""The loops of the cloud spike's offline renderer (#581), compiled with numba.

The volume is a grid tied to the camera: one column a pixel, D slices along it, evenly spaced in the
logarithm of the depth between two depths of the pixel's own (lz0 and dl, which follow where the gas is along
that pixel, so no slice is spent on empty space whatever the view). Dust is laid in the grid as optical
depth per slice, by Gaussian clouds (`splat`) or by a field read at every cell (`field_tau`); the starlight is
laid in a coarser grid of the same slices (`splat_light`); `composite` walks each column front to back.
"""
import math

import numpy as np
from numba import njit, prange

TWO_PI_15 = 15.749609945722419      # (2 pi)^1.5
MASK = 0xFFFFFFFF


# ---------------------------------------------------------------- hashes and noise

@njit(cache=True, inline="always")
def mix64(x):
    x = (x ^ (x >> np.uint64(30))) * np.uint64(0xBF58476D1CE4E5B9)
    x = (x ^ (x >> np.uint64(27))) * np.uint64(0x94D049BB133111EB)
    return x ^ (x >> np.uint64(31))


@njit(cache=True, inline="always")
def unit(x):
    return float(x >> np.uint64(11)) * (1.0 / 9007199254740992.0)


@njit(cache=True, inline="always")
def lattice(ix, iy, iz, seed):
    h = (ix * 0x8DA6B343 + iy * 0xD8163841 + iz * 0xCB1AB31F + seed) & MASK
    h ^= h >> 15
    h = (h * 0x2C1B3C6D) & MASK
    h ^= h >> 12
    h = (h * 0x297A2D39) & MASK
    h ^= h >> 15
    return h


@njit(cache=True, inline="always")
def grad(h, x, y, z):
    g = h & 15
    u = x if g < 8 else y
    v = y if g < 4 else (x if (g == 12 or g == 14) else z)
    return (u if (g & 1) == 0 else -u) + (v if (g & 2) == 0 else -v)


@njit(cache=True, inline="always")
def noise3(x, y, z, seed):
    """Gradient noise on the unit lattice, about -1 to 1, hashed per cell: no table, no period within 2^31."""
    fx, fy, fz = math.floor(x), math.floor(y), math.floor(z)
    ix, iy, iz = int(fx), int(fy), int(fz)
    x -= fx
    y -= fy
    z -= fz
    u = x * x * x * (x * (x * 6.0 - 15.0) + 10.0)
    v = y * y * y * (y * (y * 6.0 - 15.0) + 10.0)
    w = z * z * z * (z * (z * 6.0 - 15.0) + 10.0)
    a = grad(lattice(ix, iy, iz, seed), x, y, z)
    b = grad(lattice(ix + 1, iy, iz, seed), x - 1, y, z)
    c = grad(lattice(ix, iy + 1, iz, seed), x, y - 1, z)
    d = grad(lattice(ix + 1, iy + 1, iz, seed), x - 1, y - 1, z)
    e = grad(lattice(ix, iy, iz + 1, seed), x, y, z - 1)
    f = grad(lattice(ix + 1, iy, iz + 1, seed), x - 1, y, z - 1)
    g = grad(lattice(ix, iy + 1, iz + 1, seed), x, y - 1, z - 1)
    h = grad(lattice(ix + 1, iy + 1, iz + 1, seed), x - 1, y - 1, z - 1)
    ab = a + u * (b - a)
    cd = c + u * (d - c)
    ef = e + u * (f - e)
    gh = g + u * (h - g)
    return (ab + v * (cd - ab)) + w * ((ef + v * (gh - ef)) - (ab + v * (cd - ab)))


@njit(cache=True)
def turbulence(x, y, z, seed, octaves, gain, ridge, warp):
    """A fractal of `octaves` octaves of noise3, each `gain` of the one before: plain for a share 1 - ridge,
    ridged (threads where the noise crosses zero, each octave weighted by the ridge above it) for the rest;
    the point is first pushed aside by a slow noise (`warp`, in periods of the first octave). Not normalised:
    `turbulence_tables` gives its mean and spread."""
    if warp > 0.0:
        wx = noise3(0.5 * x + 11.3, 0.5 * y + 7.1, 0.5 * z + 3.7, seed + 101)
        wy = noise3(0.5 * x + 2.9, 0.5 * y + 17.7, 0.5 * z + 5.3, seed + 211)
        wz = noise3(0.5 * x + 23.1, 0.5 * y + 1.9, 0.5 * z + 13.9, seed + 307)
        x += warp * wx
        y += warp * wy
        z += warp * wz
    plain = 0.0
    ridged = 0.0
    amp = 1.0
    f = 1.0
    weight = 1.0
    for o in range(octaves):
        n = noise3(x * f + 19.19 * o, y * f + 7.77 * o, z * f + 3.33 * o, seed + 17 * o)
        plain += amp * n
        r = 1.0 - min(abs(n) * 3.0, 1.0)
        r *= r
        ridged += amp * r * weight
        weight = min(max(r * 2.0, 0.0), 1.0)
        amp *= gain
        f *= 2.0
    return (1.0 - ridge) * plain * 3.3 + ridge * (ridged * 4.0 - 1.2)


@njit(parallel=True, cache=True)
def turbulence_tables(octaves_max, gains, ridge, warp, samples, steps, step):
    """What `field_tau` needs to keep a field's mean whatever its contrast, for every count of octaves up to
    octaves_max and every gain: the turbulence's mean; its standard deviation; and, for the turbulence less
    its mean over the standard deviation of the full count of octaves, the log of the mean of exp(s t) at
    s = 0, step, ... (the turbulence is bounded, so a Gaussian's s^2 / 2 is far off at high contrast)."""
    mean = np.zeros((octaves_max + 1, len(gains)))
    std = np.zeros((octaves_max + 1, len(gains)))
    cgf = np.zeros((octaves_max + 1, len(gains), steps))
    for turn in range(2):
        for o in prange(1, octaves_max + 1):
            for gi in range(len(gains)):
                state = np.uint64(0x1234567 + 31 * gi)
                acc = np.zeros(steps)
                s1 = 0.0
                s2 = 0.0
                for _ in range(samples):
                    state = mix64(state + np.uint64(0x9E3779B97F4A7C15))
                    x = unit(state) * 4000.0
                    state = mix64(state + np.uint64(0x9E3779B97F4A7C15))
                    y = unit(state) * 4000.0
                    state = mix64(state + np.uint64(0x9E3779B97F4A7C15))
                    z = unit(state) * 4000.0
                    t = turbulence(x, y, z, 5, o, gains[gi], ridge, warp)
                    if turn == 0:
                        s1 += t
                        s2 += t * t
                    else:
                        t = (t - mean[o, gi]) / std[octaves_max, gi]
                        for k in range(steps):
                            acc[k] += math.exp(k * step * t)
                if turn == 0:
                    mean[o, gi] = s1 / samples
                    std[o, gi] = math.sqrt(max(s2 / samples - (s1 / samples) ** 2, 1e-12))
                else:
                    for k in range(steps):
                        cgf[o, gi, k] = math.log(acc[k] / samples)
    return mean, std, cgf


# ---------------------------------------------------------------- dust laid as Gaussian clouds

@njit(parallel=True, cache=True, fastmath=True)
def splat(grid, lz0, dl, pix, znear, pos, cov, amp, bands):
    """Adds to grid (H, W, D) the optical depth of n Gaussians: centre pos (camera axes: x right, y down, z
    forward, kpc), covariance cov (xx, xy, xz, yy, yz, zz), column mass amp.

    The grid's cells lie along the pixels' rays, so the Gaussian is taken to axes slanted like the ray through
    its centre (a = x - z x0 / z0, b likewise, z), where a cell is a pixel wide and a slice deep; there a
    Gaussian thinner than a cell is widened to half of one, so that the cells' centres see its mass whatever
    the slices' thickness (widening it along the camera's axes instead leaves a moire off the axis). Returns
    how many cells were read."""
    H, W, D = grid.shape
    n = pos.shape[0]
    cx, cy = 0.5 * W, 0.5 * H
    read = np.zeros(bands, np.int64)
    for b in prange(bands):
        jb0 = (b * H) // bands
        jb1 = ((b + 1) * H) // bands - 1
        for s in range(n):
            a = amp[s]
            x, y, z = pos[s, 0], pos[s, 1], pos[s, 2]
            if a == 0.0 or z <= znear:
                continue
            uc, vc = x / z, y / z
            if abs(uc) > 4.0 or abs(vc) > 4.0:       # far off the picture, where the slanted axes degenerate
                continue
            sxx, sxy, sxz, syy, syz, szz = cov[s, 0], cov[s, 1], cov[s, 2], cov[s, 3], cov[s, 4], cov[s, 5]
            det0 = sxx * (syy * szz - syz * syz) - sxy * (sxy * szz - syz * sxz) + sxz * (sxy * syz - syy * sxz)
            saa = sxx - 2.0 * uc * sxz + uc * uc * szz
            sab = sxy - uc * syz - vc * sxz + uc * vc * szz
            saz = sxz - uc * szz
            sbb = syy - 2.0 * vc * syz + vc * vc * szz
            sbz = syz - vc * szz
            jc = min(max(int(vc / pix + cy), 0), H - 1)
            ic = min(max(int(uc / pix + cx), 0), W - 1)
            fl = 0.5 * pix * z
            fz = 0.5 * dl[jc, ic] * z
            saa += fl * fl
            sbb += fl * fl
            szz += fz * fz
            rz = 3.0 * math.sqrt(szz)
            zlo = max(z - rz, znear)
            zhi = z + rz
            rb = 3.0 * math.sqrt(sbb) / zlo
            ja = max(int(math.floor((vc - rb) / pix + cy)), jb0)
            jz = min(int(math.floor((vc + rb) / pix + cy)), jb1)
            if ja > jz:
                continue
            ra = 3.0 * math.sqrt(saa) / zlo
            ia = max(int(math.floor((uc - ra) / pix + cx)), 0)
            iz = min(int(math.floor((uc + ra) / pix + cx)), W - 1)
            if ia > iz:
                continue
            det = saa * (sbb * szz - sbz * sbz) - sab * (sab * szz - sbz * saz) + saz * (sab * sbz - sbb * saz)
            if not (det > 0.0 and det0 > 0.0):
                continue
            inv = 1.0 / det
            paa = (sbb * szz - sbz * sbz) * inv
            pab = (saz * sbz - sab * szz) * inv
            paz = (sab * sbz - saz * sbb) * inv
            pbb = (saa * szz - saz * saz) * inv
            pbz = (sab * saz - saa * sbz) * inv
            pzz = (saa * sbb - sab * sab) * inv
            norm = a / (TWO_PI_15 * math.sqrt(det))
            lzlo, lzhi = math.log(zlo), math.log(zhi)
            for j in range(ja, jz + 1):
                v = (j + 0.5 - cy) * pix
                for i in range(ia, iz + 1):
                    u = (i + 0.5 - cx) * pix
                    d = dl[j, i]
                    l0 = lz0[j, i]
                    k0 = int(math.floor((lzlo - l0) / d))
                    k1 = int(math.floor((lzhi - l0) / d))
                    if k1 < 0 or k0 >= D:
                        continue
                    k0 = max(k0, 0)
                    k1 = min(k1, D - 1)
                    read[b] += k1 - k0 + 1
                    zc = math.exp(l0 + (k0 + 0.5) * d)
                    r = math.exp(d)
                    w = norm * d * math.sqrt(1.0 + u * u + v * v)
                    du, dv = u - uc, v - vc
                    for k in range(k0, k1 + 1):
                        da = du * zc
                        db = dv * zc
                        dz = zc - z
                        q = paa * da * da + pbb * db * db + pzz * dz * dz \
                            + 2.0 * (pab * da * db + paz * da * dz + pbz * db * dz)
                        if q < 9.0:
                            grid[j, i, k] += w * zc * math.exp(-0.5 * q)
                        zc *= r
    return read.sum()


@njit(cache=True)
def _normal(state):
    state = mix64(state + np.uint64(0x9E3779B97F4A7C15))
    u1 = unit(state)
    state = mix64(state + np.uint64(0x9E3779B97F4A7C15))
    u2 = unit(state)
    return math.sqrt(-2.0 * math.log(max(u1, 1e-300))) * math.cos(6.283185307179586 * u2), state


@njit(cache=True)
def _turned(R, state, angle):
    """A frame R (columns: along, across, up) turned by about `angle` radians about its up axis and 0.4 of
    that about its across axis: a branch leaves its parent mostly within the parent's sheet."""
    a, state = _normal(state)
    b, state = _normal(state)
    a *= angle
    b *= 0.4 * angle
    ca, sa, cb, sb = math.cos(a), math.sin(a), math.cos(b), math.sin(b)
    Q = np.array(((ca * cb, -sa, ca * sb), (sa * cb, ca, sa * sb), (-sb, 0.0, cb)))
    return R @ Q, state


@njit(cache=True)
def expand(centre, F, normal, sigma, mass, seed, pix, znear, half_w, half_h, lod, levels, children, ratio,
           spread, uneven, keep, flat, turn, pos, cov, amp):
    """Each cloud as the Gaussians of its hierarchy, down to the level where a clump is `lod` pixels or
    `levels` deep. centre is in camera axes; F maps the cloud's shape at birth (world axes) to its shape now
    (camera axes); normal is the gas layer's at birth (world axes).

    A clump is an ellipsoid, its length sigma along its own axis, narrower across and flatter still. Its
    `children` sub-clumps are strung along that axis (`spread` of its length, each a little off the line),
    each `ratio` of its length, of unequal masses (log-normal, sigma `uneven`), and each turned from its
    parent's axis by about `turn`: a crooked thread that branches. A share `keep` of a clump's mass stays as
    its own haze. Returns the count written (or -1 when pos is too short)."""
    n = 0
    cap = pos.shape[0]
    room = (levels + 1) * children + 1
    s_c = np.zeros((room, 3))
    s_sig = np.zeros(room)
    s_mass = np.zeros(room)
    s_R = np.zeros((room, 3, 3))
    s_ax = np.zeros((room, 2))
    s_lvl = np.zeros(room, np.int64)
    s_seed = np.zeros(room, np.uint64)
    w = np.zeros(children)
    for c in range(centre.shape[0]):
        if mass[c] <= 0.0:
            continue
        cz = centre[c, 2]
        reach = 16.0 * sigma[c]
        if cz + reach <= znear:
            continue
        zz = max(cz, znear)
        if abs(centre[c, 0]) - reach > half_w * (zz + reach) or abs(centre[c, 1]) - reach > half_h * (zz + reach):
            continue
        Fc = F[c]
        # the cloud's own frame at birth: up along the layer's normal, along a random direction in the layer
        state = mix64(seed[c] ^ np.uint64(0xA5A5A5A5))
        nz = normal[c] / (math.sqrt(normal[c, 0] ** 2 + normal[c, 1] ** 2 + normal[c, 2] ** 2) + 1e-30)
        g0, state = _normal(state)
        g1, state = _normal(state)
        g2, state = _normal(state)
        t = np.array((g0, g1, g2))
        t = t - (t @ nz) * nz
        t /= math.sqrt(t @ t) + 1e-30
        b = np.array((nz[1] * t[2] - nz[2] * t[1], nz[2] * t[0] - nz[0] * t[2], nz[0] * t[1] - nz[1] * t[0]))
        s_c[0] = 0.0
        s_sig[0] = sigma[c]
        s_mass[0] = mass[c]
        for q in range(3):
            s_R[0, q, 0] = t[q]
            s_R[0, q, 1] = b[q]
            s_R[0, q, 2] = nz[q]
        state = mix64(state + np.uint64(1))
        s_ax[0, 0] = 0.5 + 0.4 * unit(state)
        s_ax[0, 1] = flat
        s_lvl[0] = 0
        s_seed[0] = state
        top = 1
        while top > 0:
            top -= 1
            oc = s_c[top].copy()
            sig = s_sig[top]
            m = s_mass[top]
            R = s_R[top].copy()
            ab, ac = s_ax[top, 0], s_ax[top, 1]
            lvl = s_lvl[top]
            state = s_seed[top]
            p = Fc @ oc
            px, py, pz = centre[c, 0] + p[0], centre[c, 1] + p[1], centre[c, 2] + p[2]
            split = lvl < levels and sig > lod * pix * max(pz, znear)
            own = m * keep if split else m
            if own > 0.0:
                if n >= cap:
                    return -1
                M = Fc @ R
                s0, s1, s2 = sig * sig, (ab * sig) ** 2, (ac * sig) ** 2
                pos[n, 0], pos[n, 1], pos[n, 2] = px, py, pz
                cov[n, 0] = s0 * M[0, 0] * M[0, 0] + s1 * M[0, 1] * M[0, 1] + s2 * M[0, 2] * M[0, 2]
                cov[n, 1] = s0 * M[0, 0] * M[1, 0] + s1 * M[0, 1] * M[1, 1] + s2 * M[0, 2] * M[1, 2]
                cov[n, 2] = s0 * M[0, 0] * M[2, 0] + s1 * M[0, 1] * M[2, 1] + s2 * M[0, 2] * M[2, 2]
                cov[n, 3] = s0 * M[1, 0] * M[1, 0] + s1 * M[1, 1] * M[1, 1] + s2 * M[1, 2] * M[1, 2]
                cov[n, 4] = s0 * M[1, 0] * M[2, 0] + s1 * M[1, 1] * M[2, 1] + s2 * M[1, 2] * M[2, 2]
                cov[n, 5] = s0 * M[2, 0] * M[2, 0] + s1 * M[2, 1] * M[2, 1] + s2 * M[2, 2] * M[2, 2]
                amp[n] = own
                n += 1
            if not split:
                continue
            total = 0.0
            for k in range(children):
                g, state = _normal(state)
                w[k] = math.exp(uneven * g)
                total += w[k]
            for k in range(children):
                gx, state = _normal(state)
                gy, state = _normal(state)
                gz, state = _normal(state)
                along = ((k + 0.5) / children * 2.0 - 1.0) * spread + 0.15 * gx
                o = R @ np.array((along * sig, 0.45 * gy * ab * sig, 0.45 * gz * ac * sig))
                s_c[top] = oc + o
                s_sig[top] = sig * ratio
                s_mass[top] = m * (1.0 - keep) * w[k] / total
                Rk, state = _turned(R, state, turn)
                s_R[top] = Rk
                state = mix64(state + np.uint64(k + 1))
                s_ax[top, 0] = 0.4 + 0.3 * unit(state)
                state = mix64(state + np.uint64(k + 7))
                s_ax[top, 1] = 0.3 + 0.2 * unit(state)
                s_lvl[top] = lvl + 1
                s_seed[top] = mix64(state ^ np.uint64(0x5851F42D4C957F2D))
                top += 1
    return n


# ---------------------------------------------------------------- what a field reads of the run

@njit(parallel=True, cache=True, fastmath=True)
def splat_fields(grid, lz0, dl, pix, znear, pos, h, amp, values, peak, bands):
    """Adds n round Gaussians of width h to a grid (H, W, D, C) of the camera: amp times values[n, C] times a
    Gaussian of integral 1 (per kpc^3), or of height 1 at its centre when `peak` (less when a cell is wider
    than it, so that it keeps its volume). Read at the cells' centres,
    in the grid's slanted axes and widened to 0.6 of a cell as `splat` does."""
    H, W, D, C = grid.shape
    n = pos.shape[0]
    cx, cy = 0.5 * W, 0.5 * H
    for b in prange(bands):
        jb0 = (b * H) // bands
        jb1 = ((b + 1) * H) // bands - 1
        for s in range(n):
            x, y, z = pos[s, 0], pos[s, 1], pos[s, 2]
            if amp[s] == 0.0 or z <= znear:
                continue
            uc, vc = x / z, y / z
            if abs(uc) > 4.0 or abs(vc) > 4.0:       # far off the picture, where the slanted axes degenerate
                continue
            jc = min(max(int(vc / pix + cy), 0), H - 1)
            ic = min(max(int(uc / pix + cx), 0), W - 1)
            hh = h[s] * h[s]
            fl = 0.6 * pix * z
            fz = 0.6 * dl[jc, ic] * z
            saa = hh * (1.0 + uc * uc) + fl * fl
            sab = hh * uc * vc
            saz = -hh * uc
            sbb = hh * (1.0 + vc * vc) + fl * fl
            sbz = -hh * vc
            szz = hh + fz * fz
            rz = 3.0 * math.sqrt(szz)
            zlo = max(z - rz, znear)
            zhi = z + rz
            rb = 3.0 * math.sqrt(sbb) / zlo
            ja = max(int(math.floor((vc - rb) / pix + cy)), jb0)
            jz = min(int(math.floor((vc + rb) / pix + cy)), jb1)
            if ja > jz:
                continue
            ra = 3.0 * math.sqrt(saa) / zlo
            ia = max(int(math.floor((uc - ra) / pix + cx)), 0)
            iz = min(int(math.floor((uc + ra) / pix + cx)), W - 1)
            if ia > iz:
                continue
            det = saa * (sbb * szz - sbz * sbz) - sab * (sab * szz - sbz * saz) + saz * (sab * sbz - sbb * saz)
            if not det > 0.0:
                continue
            inv = 1.0 / det
            paa = (sbb * szz - sbz * sbz) * inv
            pab = (saz * sbz - sab * szz) * inv
            paz = (sab * sbz - saz * sbb) * inv
            pbb = (saa * szz - saz * saz) * inv
            pbz = (sab * saz - saa * sbz) * inv
            pzz = (saa * sbb - sab * sab) * inv
            norm = amp[s] * math.sqrt(hh * hh * hh / det) if peak else amp[s] / (TWO_PI_15 * math.sqrt(det))
            lzlo, lzhi = math.log(zlo), math.log(zhi)
            for j in range(ja, jz + 1):
                dv = (j + 0.5 - cy) * pix - vc
                for i in range(ia, iz + 1):
                    du = (i + 0.5 - cx) * pix - uc
                    d = dl[j, i]
                    l0 = lz0[j, i]
                    k0 = max(int(math.floor((lzlo - l0) / d)), 0)
                    k1 = min(int(math.floor((lzhi - l0) / d)), D - 1)
                    if k1 < k0:
                        continue
                    zc = math.exp(l0 + (k0 + 0.5) * d)
                    ratio = math.exp(d)
                    for k in range(k0, k1 + 1):
                        da = du * zc
                        db = dv * zc
                        dz = zc - z
                        q = paa * da * da + pbb * db * db + pzz * dz * dz \
                            + 2.0 * (pab * da * db + paz * da * dz + pbz * db * dz)
                        if q < 9.0:
                            g = norm * math.exp(-0.5 * q)
                            for c in range(C):
                                grid[j, i, k, c] += g * values[s, c]
                        zc *= ratio


@njit(parallel=True, cache=True, fastmath=True)
def field_tau(tau, lz0, dl, pix, fields, lz0f, dlf, cam_to_world, origin, kappa, weights, offsets, seeds, wavelength,
              contrast, contrast_gas, gain, gain_gas, rho_ref, ridge, warp, mean_t, std_t, cgf, cgf_step, gains,
              octaves_max, lod, opening, floor, samples_max, clouds):
    """Adds to tau (H, W, D) the optical depth of a field read at every cell.

    fields (h, w, d, 11) is the run on a coarser grid of the same camera: the gas density, the density times
    where its matter was at two epochs less where it is now (3 + 3), how open the place is (bubbles), the
    density of the dust the gas bears, and the density times how much the flow has squeezed a pattern since
    each epoch (2), each of its columns with its own depths (lz0f, dlf) and read at the cell's own depth. The
    field is that dust times exp(contrast * t), t the turbulence read
    at the point the matter came from at each epoch (so the pattern rides the mean flow and is sheared by it),
    the two epochs blended by `weights`; contrast and the fine octaves' gain rise with the gas density (denser
    gas, harder and finer texture); bubbles empty it and pile a part of what they held on their rim. Octaves
    finer than `lod` pixels once squeezed by the flow are left out and the field's mean kept. A slice thicker
    than half the finest period is read at several depths (up to samples_max, then the finest octaves go too),
    shaken from cell to cell.
    `clouds` (share at the reference density, its rise per e-fold of gas density, least, most) is the share of
    the dust left to clouds drawn apart: the field takes the rest. Returns how many cells held dust, how many
    times the turbulence was read and how many octaves in all."""
    H, W, D = tau.shape
    h, w, d, _ = fields.shape
    fy, fx = h / H, w / W
    cx, cy = 0.5 * W, 0.5 * H
    ng = len(gains)
    count = np.zeros((H, 3), np.int64)
    for j in prange(H):
        f = np.zeros(11)
        oct_e = np.zeros(2, np.int64)
        mean_e = np.zeros(2)
        wn = np.zeros(4)
        an = np.zeros(4)
        sn = np.zeros(4)
        v = (j + 0.5 - cy) * pix
        yc = min(max((j + 0.5) * fy - 0.5, 0.0), h - 1.001)
        j0 = int(yc)
        wy = yc - j0
        for i in range(W):
            u = (i + 0.5 - cx) * pix
            xc = min(max((i + 0.5) * fx - 0.5, 0.0), w - 1.001)
            i0 = int(xc)
            wx = xc - i0
            wn[0], wn[1], wn[2], wn[3] = (1 - wy) * (1 - wx), (1 - wy) * wx, wy * (1 - wx), wy * wx
            step = dl[j, i]
            l0 = lz0[j, i]
            sec = math.sqrt(1.0 + u * u + v * v)
            for n in range(4):                 # the four coarse columns round the pixel, each at its own depths
                jj = j0 + (n >> 1)
                ii = i0 + (n & 1)
                sn[n] = step / dlf[jj, ii]
                an[n] = (l0 - lz0f[jj, ii]) / dlf[jj, ii] - 0.5 + 0.5 * sn[n]
            for k in range(D):
                for c in range(11):
                    f[c] = 0.0
                for n in range(4):
                    kc = an[n] + k * sn[n]
                    if kc <= -0.5 or kc >= d - 0.5:
                        continue
                    kc = min(max(kc, 0.0), d - 1.001)
                    k0 = int(kc)
                    wk = kc - k0
                    jj = j0 + (n >> 1)
                    ii = i0 + (n & 1)
                    for c in range(11):
                        f[c] += wn[n] * ((1 - wk) * fields[jj, ii, k0, c] + wk * fields[jj, ii, k0 + 1, c])
                rho = f[0]
                if not rho > floor:
                    continue
                zc = math.exp(l0 + (k + 0.5) * step)
                lr = math.log(rho / rho_ref)
                kk = min(max(contrast + contrast_gas * lr, 0.2), 2.6)
                gg = min(max(gain + gain_gas * lr, gains[0]), gains[ng - 1])
                gi = min(int((gg - gains[0]) / (gains[1] - gains[0])), ng - 2)
                gw = (gg - gains[gi]) / (gains[1] - gains[0])
                thick = zc * step
                full = (1 - gw) * std_t[octaves_max, gi] + gw * std_t[octaves_max, gi + 1]
                norm = 0.0
                for e in range(2):
                    norm += weights[e] * weights[e]
                norm = math.sqrt(norm)
                samples = 1
                level = 0.0                                          # the log of the mean of exp(kk t)
                for e in range(2):
                    if weights[e] <= 0.0:
                        continue
                    squeeze = max(f[9 + e] / rho, 1.0)
                    o = int(math.log2(max(wavelength / (squeeze * lod * pix * zc), 1.0))) + 1
                    o = min(max(o, 1), octaves_max)
                    need = int(math.ceil(2.0 * thick * squeeze / (wavelength / 2.0 ** (o - 1))))
                    if need > samples_max:
                        need = samples_max
                        o = min(max(int(math.log2(max(wavelength * samples_max / (2.0 * thick * squeeze), 1.0))) + 1, 1), o)
                    samples = max(samples, need)
                    oct_e[e] = o
                    mean_e[e] = (1 - gw) * mean_t[o, gi] + gw * mean_t[o, gi + 1]
                    sx = min(kk * weights[e] / norm / cgf_step, cgf.shape[2] - 1.001)
                    s0 = int(sx)
                    ws = sx - s0
                    level += (1 - gw) * ((1 - ws) * cgf[o, gi, s0] + ws * cgf[o, gi, s0 + 1]) \
                        + gw * ((1 - ws) * cgf[o, gi + 1, s0] + ws * cgf[o, gi + 1, s0 + 1])
                norm *= full
                count[j, 0] += 1
                for e in range(2):
                    if weights[e] > 0.0:
                        count[j, 1] += samples
                        count[j, 2] += samples * oct_e[e]
                tex = 0.0
                # the depths are shaken per cell: read at the same share of every slice, a field finer than a
                # slice draws a moire of the slices
                shake = (lattice(i, j, k, 9781) & 0xFFFF) / 65536.0
                for ss in range(samples):
                    zs = math.exp(l0 + (k + (ss + shake) / samples) * step)
                    px, py, pz = u * zs, v * zs, zs
                    gx = cam_to_world[0, 0] * px + cam_to_world[0, 1] * py + cam_to_world[0, 2] * pz + origin[0]
                    gy = cam_to_world[1, 0] * px + cam_to_world[1, 1] * py + cam_to_world[1, 2] * pz + origin[1]
                    gz = cam_to_world[2, 0] * px + cam_to_world[2, 1] * py + cam_to_world[2, 2] * pz + origin[2]
                    t = 0.0
                    for e in range(2):
                        if weights[e] <= 0.0:
                            continue
                        qx = (gx - f[1 + 3 * e] / rho) / wavelength + offsets[e, 0]
                        qy = (gy - f[2 + 3 * e] / rho) / wavelength + offsets[e, 1]
                        qz = (gz - f[3 + 3 * e] / rho) / wavelength + offsets[e, 2]
                        t += weights[e] * (turbulence(qx, qy, qz, seeds[e], oct_e[e], gg, ridge, warp) - mean_e[e])
                    t /= norm
                    tex += math.exp(kk * t - level)
                tex /= samples
                if opening > 0.0:
                    op = f[7] * opening
                    tex *= math.exp(-3.0 * op) * (1.0 + 6.0 * op)
                mine = 1.0 - min(max(clouds[0] + clouds[1] * lr, clouds[2]), clouds[3])
                tau[j, i, k] += kappa * mine * f[8] * tex * thick * sec
    return count.sum(axis=0)


# ---------------------------------------------------------------- light

@njit(parallel=True, cache=True, fastmath=True)
def splat_light(grid, lz0, dl, pix, znear, pos, sig, rgb, bands):
    """Adds n stars to a light grid (h, w, D + 2, 4): each star's flux (rgb[n, 4]: red, green, blue and how
    young) spread over a round Gaussian of sig[n] cells, in the slice of each column the star's depth falls
    in (shared between the two slices its depth lies between). Slice 0 holds what is in front of a column's
    first depth and slice D + 1 what is behind its last."""
    H, W, D2, C = grid.shape
    D = D2 - 2
    n = pos.shape[0]
    cx, cy = 0.5 * W, 0.5 * H
    for b in prange(bands):
        jb0 = (b * H) // bands
        jb1 = ((b + 1) * H) // bands - 1
        for s in range(n):
            x, y, z = pos[s, 0], pos[s, 1], pos[s, 2]
            if z <= znear:
                continue
            fx = x / (z * pix) + cx
            fy = y / (z * pix) + cy
            sg = sig[s]
            r = int(math.ceil(3.0 * sg))
            ja, jz = max(int(fy) - r, jb0), min(int(fy) + r, jb1)
            if ja > jz:
                continue
            ia, iz = max(int(fx) - r, 0), min(int(fx) + r, W - 1)
            if ia > iz:
                continue
            lz = math.log(z)
            inv = 0.5 / (sg * sg)
            norm = 1.0 / (6.283185307179586 * sg * sg)
            for j in range(ja, jz + 1):
                dy = j + 0.5 - fy
                for i in range(ia, iz + 1):
                    dx = i + 0.5 - fx
                    q = (dx * dx + dy * dy) * inv
                    if q > 4.5:
                        continue
                    g = norm * math.exp(-q)
                    # between the two slices whose centres it lies between, so that its depth has no steps
                    f = (lz - lz0[j, i]) / dl[j, i] + 0.5
                    k = int(math.floor(f))
                    wk = f - k
                    if k < 0:
                        k, wk = 0, 0.0
                    elif k > D:
                        k, wk = D, 1.0
                    for c in range(C):
                        grid[j, i, k, c] += g * (1.0 - wk) * rgb[s, c]
                        grid[j, i, k + 1, c] += g * wk * rgb[s, c]


@njit(cache=True, inline="always")
def light_up_to(cum, j, i, x, D, c):
    """The light of column (j, i) of a cumulated light grid in front of the depth x (in slices of that column,
    0 at its first depth): what is in front of the column's first depth is all in front, what is behind its
    last all behind."""
    if x <= 0.0:
        return cum[j, i, 0, c]
    if x >= D:
        return cum[j, i, D, c]
    b = int(x)
    return cum[j, i, b, c] + (x - b) * (cum[j, i, b + 1, c] - cum[j, i, b, c])


@njit(parallel=True, cache=True, fastmath=True)
def resample_light(cum, lz0p, dlp, lz0, dl, out):
    """A light grid (cumulated along depth, on a grid twice coarser with its own depths per column) added to
    `out` (h, w, D + 2, C), each column's light put at its own depths."""
    h, w, D2, C = out.shape
    D = D2 - 2
    hp, wp = cum.shape[0], cum.shape[1]
    for j in prange(h):
        yc = min(max((j + 0.5) * 0.5 - 0.5, 0.0), hp - 1.001) if hp > 1 else 0.0
        j0 = int(yc)
        wy = yc - j0
        j1 = min(j0 + 1, hp - 1)
        for i in range(w):
            xc = min(max((i + 0.5) * 0.5 - 0.5, 0.0), wp - 1.001) if wp > 1 else 0.0
            i0 = int(xc)
            wx = xc - i0
            i1 = min(i0 + 1, wp - 1)
            for n in range(4):
                jj = j0 if n < 2 else j1
                ii = i0 if (n & 1) == 0 else i1
                wn = ((1 - wy) if n < 2 else wy) * ((1 - wx) if (n & 1) == 0 else wx)
                if wn <= 0.0:
                    continue
                a = (lz0[j, i] - lz0p[jj, ii]) / dlp[jj, ii]
                step = dl[j, i] / dlp[jj, ii]
                for c in range(C):
                    before = light_up_to(cum, jj, ii, a, D, c)
                    out[j, i, 0, c] += wn * before
                    for k in range(D):
                        upto = light_up_to(cum, jj, ii, a + (k + 1) * step, D, c)
                        out[j, i, k + 1, c] += wn * (upto - before)
                        before = upto
                    out[j, i, D + 1, c] += wn * (cum[jj, ii, D + 1, c] - before)


@njit(parallel=True, cache=True, fastmath=True)
def composite(tau, lz0, dl, cum, lz0c, dlc, kappa, glow_kappa, glow_young, rgb, column, glow):
    """Walks each column front to back: the light of each slice dimmed by the dust in front of it and half of
    its own slice's (kappa per colour), the dust's own glow (its optical depth times one plus glow_young times
    the young light there) dimmed the same way at glow_kappa, and the whole column of dust. The light is a
    coarser grid cumulated along depth; each of the four columns round a pixel is read at the pixel's own
    depths, so that light and dust keep their order whatever the grids."""
    H, W, D = tau.shape
    h, w = cum.shape[0], cum.shape[1]
    fy, fx = h / H, w / W
    for j in prange(H):
        yc = min(max((j + 0.5) * fy - 0.5, 0.0), h - 1.001)
        j0 = int(yc)
        wy = yc - j0
        wn = np.zeros(4)
        a = np.zeros(4)
        st = np.zeros(4)
        before = np.zeros((4, 4))
        e = np.zeros(4)
        for i in range(W):
            xc = min(max((i + 0.5) * fx - 0.5, 0.0), w - 1.001)
            i0 = int(xc)
            wx = xc - i0
            wn[0], wn[1], wn[2], wn[3] = (1 - wy) * (1 - wx), (1 - wy) * wx, wy * (1 - wx), wy * wx
            r = 0.0
            g = 0.0
            bl = 0.0
            for n in range(4):
                jj = j0 + (n >> 1)
                ii = i0 + (n & 1)
                a[n] = (lz0[j, i] - lz0c[jj, ii]) / dlc[jj, ii]
                st[n] = dl[j, i] / dlc[jj, ii]
                for c in range(4):
                    before[n, c] = light_up_to(cum, jj, ii, a[n], D, c)
                r += wn[n] * before[n, 0]
                g += wn[n] * before[n, 1]
                bl += wn[n] * before[n, 2]
            t = 0.0
            gl = 0.0
            zc = math.exp(lz0[j, i] + 0.5 * dl[j, i])
            ratio = math.exp(dl[j, i])
            for k in range(D):
                tk = tau[j, i, k]
                tm = t + 0.5 * tk
                e[0] = 0.0
                e[1] = 0.0
                e[2] = 0.0
                e[3] = 0.0
                for n in range(4):
                    jj = j0 + (n >> 1)
                    ii = i0 + (n & 1)
                    x = a[n] + (k + 1) * st[n]
                    for c in range(4):
                        upto = light_up_to(cum, jj, ii, x, D, c)
                        e[c] += wn[n] * (upto - before[n, c])
                        before[n, c] = upto
                if e[0] + e[1] + e[2] > 0.0:
                    r += e[0] * math.exp(-kappa[0] * tm)
                    g += e[1] * math.exp(-kappa[1] * tm)
                    bl += e[2] * math.exp(-kappa[2] * tm)
                if tk > 0.0:
                    gl += tk * (1.0 + glow_young * e[3] / (zc * dl[j, i])) * math.exp(-glow_kappa * tm)
                t += tk
                zc *= ratio
            for n in range(4):
                jj = j0 + (n >> 1)
                ii = i0 + (n & 1)
                r += wn[n] * (cum[jj, ii, D + 1, 0] - before[n, 0]) * math.exp(-kappa[0] * t)
                g += wn[n] * (cum[jj, ii, D + 1, 1] - before[n, 1]) * math.exp(-kappa[1] * t)
                bl += wn[n] * (cum[jj, ii, D + 1, 2] - before[n, 2]) * math.exp(-kappa[2] * t)
            rgb[j, i, 0], rgb[j, i, 1], rgb[j, i, 2] = r, g, bl
            column[j, i] = t
            glow[j, i] = gl
