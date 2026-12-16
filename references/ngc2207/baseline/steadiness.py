#!/usr/bin/env python3
"""How steadily a flight's video is drawn (#582): pops and sweeps, in numbers.

    uv run --with numpy references/ngc2207/baseline/steadiness.py <video> [<video> ...]
    uv run --with numpy references/ngc2207/baseline/steadiness.py --pair <video> <video>

Each video is read through ffmpeg as grey frames 480 wide, and two things are measured:

- pops, as #297 looked for them: the mean absolute difference of each frame to the one before,
  against the median of the six around it. A frame that pops stands well over 2.
- sweeps, as #355 and #396 measured them in boxes: the frame cut into 16 by 9 boxes, each box's
  mean level followed in time, its slow drift (a second's moving mean) taken out. What is left is
  what comes and goes within a second, a boundary crossing a lane or a lane blinking; its largest
  swing in any box and the 99th percentile over all boxes and frames are given in 8-bit levels.

One JSON line a video.

With --pair, two draws of the same flight (the four slabs and the volume): the camera moves the
same matter through the same boxes in both, so what comes and goes within a second in one and not
in the other is the drawing's. The second line gives, of the difference of the two box by box,
its fast part's largest swing, 99th percentile and RMS, and for the five worst moments, a second
apart at least, the fast part of each draw there: the one that moves is the one at fault.
"""
import json
import subprocess
import sys

import numpy as np

WIDTH, HEIGHT = 480, 270
BOXES = (16, 9)


def frames(path):
    raw = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-vf", f"scale={WIDTH}:{HEIGHT}", "-pix_fmt", "gray",
         "-f", "rawvideo", "-"], check=True, capture_output=True).stdout
    return np.frombuffer(raw, np.uint8).reshape(-1, HEIGHT, WIDTH).astype(np.float32)


def rate(path):
    out = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=r_frame_rate",
         "-of", "csv=p=0", path], check=True, capture_output=True, text=True).stdout.strip()
    a, b = out.split("/")
    return float(a) / float(b)


def boxed(f):
    bx, by = BOXES
    return f.reshape(len(f), by, HEIGHT // by, bx, WIDTH // bx).mean(axis=(2, 4))


def fast(series, fps):
    """What is left of each box's level once a second's moving mean is taken out."""
    span = int(round(fps)) | 1
    kernel = np.ones(span, np.float32) / span
    pad = span // 2
    padded = np.pad(series, ((pad, pad), (0, 0), (0, 0)), mode="edge")
    drift = np.apply_along_axis(lambda s: np.convolve(s, kernel, mode="valid"), 0, padded)
    return (series - drift)[pad:-pad], pad


def pair(first, second):
    fps = rate(first)
    a, b = boxed(frames(first)), boxed(frames(second))
    count = min(len(a), len(b))
    a, b = a[:count], b[:count]
    apart, pad = fast(a - b, fps)
    own_a, _ = fast(a, fps)
    own_b, _ = fast(b, fps)
    size = np.abs(apart)
    worst = []
    order = np.argsort(size, axis=None)[::-1]
    for flat in order:
        t, y, x = np.unravel_index(int(flat), size.shape)
        if all(abs(t - w["frame"] + pad) >= fps for w in worst):
            worst.append({"frame": int(t + pad), "box": [int(x), int(y)],
                          "apart": round(float(apart[t, y, x]), 2),
                          "first": round(float(own_a[t, y, x]), 2),
                          "second": round(float(own_b[t, y, x]), 2)})
        if len(worst) == 5:
            break
    return {
        "first": first, "second": second, "frames": int(count),
        "apart_max_levels": round(float(size.max()), 2),
        "apart_p99_levels": round(float(np.percentile(size, 99)), 2),
        "apart_rms_levels": round(float(np.sqrt((apart ** 2).mean())), 3),
        "first_rms_levels": round(float(np.sqrt((own_a ** 2).mean())), 3),
        "second_rms_levels": round(float(np.sqrt((own_b ** 2).mean())), 3),
        "worst": worst,
    }


def measure(path):
    f = frames(path)
    fps = rate(path)
    step = np.abs(f[1:] - f[:-1]).mean(axis=(1, 2))
    ratios = []
    for i in range(3, len(step) - 3):
        around = np.concatenate([step[i - 3:i], step[i + 1:i + 4]])
        ratios.append((step[i] / max(float(np.median(around)), 1e-3), i + 1))
    worst = max(ratios)
    left, pad = fast(boxed(f), fps)
    left = np.abs(left)
    at = np.unravel_index(int(np.argmax(left)), left.shape)
    return {
        "video": path, "frames": int(len(f)), "fps": fps,
        "step_mean": round(float(step.mean()), 3),
        "pop_worst_ratio": round(float(worst[0]), 2), "pop_worst_frame": int(worst[1]),
        "pops_over_2": int(sum(1 for r, _ in ratios if r > 2)),
        "sweep_max_levels": round(float(left.max()), 2), "sweep_max_frame": int(at[0] + pad),
        "sweep_max_box": [int(at[2]), int(at[1])],
        "sweep_p99_levels": round(float(np.percentile(left, 99)), 2),
        "sweep_rms_levels": round(float(np.sqrt((left ** 2).mean())), 3),
    }


if __name__ == "__main__":
    videos = [a for a in sys.argv[1:] if a != "--pair"]
    for video in videos:
        print(json.dumps(measure(video)))
    if "--pair" in sys.argv[1:] and len(videos) == 2:
        print(json.dumps(pair(*videos)))
