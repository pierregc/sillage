"""flicker.py <video>: how much the pink light blinks, block by block.

Pink per 24x24 block of a 480-wide copy, over time. A block's series against its own 1 s moving average
gives the fast part (blinking); against its 4 s average, the slow part. Both as a share of the block's
mean, over blocks that hold pink. Also the steepest rise and fall of a block, in its mean a second."""
import subprocess, sys
import numpy as np

path = sys.argv[1]
fps = 30
raw = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vf", "scale=480:270", "-f", "rawvideo",
                      "-pix_fmt", "rgb24", "-"], capture_output=True, check=True).stdout
f = np.frombuffer(raw, np.uint8).reshape(-1, 270, 480, 3).astype(float)
r, g, b = f[..., 0], f[..., 1], f[..., 2]
pink = np.clip(np.minimum(r - g - 30, b - g + 5), 0, None)
B = 24
n = len(f)
blocks = pink[:, :264, :].reshape(n, 11, B, 20, B).sum((2, 4)).reshape(n, -1)


def moving(x, w):
    k = np.ones(w) / w
    pad = np.pad(x, ((w // 2, w - 1 - w // 2), (0, 0)), mode="edge")
    return np.stack([np.convolve(pad[:, j], k, mode="valid") for j in range(x.shape[1])], 1)


edge = fps // 2
mean = blocks.mean(0)
held = mean > np.percentile(mean, 75)
blocks = blocks[:n - fps]  # the last second: the flight ends there
n = len(blocks)
fast = np.abs(blocks - moving(blocks, fps))[edge:-edge, held].mean(0) / mean[held]
slow = np.abs(moving(blocks, fps) - moving(blocks, 4 * fps))[2 * fps:-2 * fps, held].mean(0) / mean[held]
rate = np.diff(moving(blocks, 5), axis=0)[edge:-edge, held] * fps / mean[held]
tot = pink[:n].reshape(n, -1).sum(1)
print(f"frames {n}; pink per second (x1e3): " + " ".join(f"{x / 1e3:.0f}" for x in tot[::fps]))
print(f"fast part (blink) median {np.median(fast):.3f}  90th {np.percentile(fast, 90):.3f}")
print(f"slow part (1-4 s) median {np.median(slow):.3f}  90th {np.percentile(slow, 90):.3f}")
print(f"steepest rise {rate.max():.2f}, fall {rate.min():.2f} (block means a second)")
