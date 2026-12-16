"""A take's stored frames for the cloud spike (#581): positions, what each particle is, each galaxy's centre and
spin. The layout is RecordingFile.swift's, version 7 (references/antennae/tools/tails.py reads it the same way)."""
import json
import struct

import numpy as np

MYR = 4.714          # megayears in one time unit of the solver
GAS = 2              # the component drawn as dust


class Take:
    def __init__(self, folder):
        self.path = f"{folder}/take.sillage"
        with open(self.path, "rb") as f:
            magic, version, n_head = f.read(8), *struct.unpack("<QQ", f.read(16))
            if magic != b"SILLAGE\n" or version != 7:
                raise SystemExit(f"{self.path}: not a version 7 take")
            head = json.loads(f.read(n_head))
        base = 24 + n_head
        n, g, frames = head["particleCount"], head["galaxyCount"], head["frameCount"]
        self.n, self.galaxies, self.frames = n, g, frames

        def field(k, kind):
            return np.fromfile(self.path, kind, n, offset=base + 4 * k * n)
        self.population = field(0, np.float32)
        self.luminosity = field(1, np.float32)
        self.formation = field(2, np.float32).astype(np.float64) * MYR       # when a gas particle forms its star
        self.component = field(5, np.uint32)
        self.galaxy = field(6, np.uint32)
        off = base + 28 * n
        fr = np.fromfile(self.path, np.float32, frames * 8, offset=off).reshape(frames, 8)
        self.times = fr[:, 0].astype(np.float64) * MYR
        self._origin, self._extent = fr[:, 1:4].astype(np.float64), fr[:, 4].astype(np.float64)
        off += frames * 32
        rest = np.fromfile(self.path, np.float32, frames * (g - 1) * 3, offset=off).reshape(frames, g - 1, 3)
        self.centres = np.concatenate([fr[:, None, 5:8], rest], axis=1).astype(np.float64)   # (frames, g, 3)
        off += frames * (g - 1) * 12
        disks = np.fromfile(self.path, np.float32, frames * g * 4, offset=off).reshape(frames, g, 4)
        self.spins = disks[:, :, :3].astype(np.float64)
        off += frames * g * 16
        self._positions = np.memmap(self.path, np.uint64, "r", offset=off, shape=(frames, n))

    def frame_at(self, myr):
        return int(np.argmin(np.abs(self.times - myr)))

    def positions(self, frame, which=None):
        """Positions (kpc, float32) of the particles `which` (indices or a mask; all when None) in a stored frame."""
        w = self._positions[frame] if which is None else self._positions[frame][which]
        w = np.asarray(w)
        scale = self._extent[frame] / float((1 << 21) - 1)
        out = np.empty((len(w), 3), np.float32)
        for axis, shift in enumerate((0, 21, 42)):
            out[:, axis] = ((w >> np.uint64(shift)) & np.uint64(0x1FFFFF)).astype(np.float64) * scale \
                + self._origin[frame, axis]
        return out
