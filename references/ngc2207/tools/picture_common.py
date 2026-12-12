"""Shared helpers of the picture tools (picture_layers.py, picture_arms.py, picture_zones.py): the pictures' paths,
photo-match.py's mask, a similarity transform from a source picture onto heic2414a's frame, bilinear warping, small
image filters (numpy and Pillow only) and the layers' file names. Frame positions are fractions of heic2414a's
width, x right and y down, as frame.py has them."""
import importlib.util
import json
import math
import os

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None

HERE = os.path.dirname(os.path.abspath(__file__))
PICTURE = os.path.join(HERE, "..", "picture")
SCRIPTS = os.path.join(HERE, "..", "..", "..", "scripts")
OUT_W, OUT_H = 512, 240
FRAME_WORK = 2048


def load_script(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), os.path.join(SCRIPTS, name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


pm = load_script("photo-match")
pm.BODY_SHARE = 0.02
blur = pm.blur
FRAME = json.load(open(os.path.join(PICTURE, "frame.json")))
ASPECT = FRAME["height"] / FRAME["width"]


def read_rgb(path, width, box=None):
    """A picture (or a box of it, in pixels) resized to `width` px across, floats 0..1."""
    image = Image.open(path)
    if box:
        image = image.crop(box)
    else:
        image.draft("RGB", (width, width))
    image = image.convert("RGB")
    if image.width != width:
        image = image.resize((width, max(round(image.height * width / image.width), 1)), Image.LANCZOS)
    return np.asarray(image, dtype=np.float32) / 255


def to_linear(rgb):
    return np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4).astype(np.float32)


def luma(linear):
    return linear @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)


def sample(img, x, y):
    """Bilinear samples of a 2-D image at float pixel positions; second result is where they fall inside."""
    h, w = img.shape
    inside = (x >= 0) & (x <= w - 1) & (y >= 0) & (y <= h - 1)
    x = np.clip(x, 0, w - 1.001)
    y = np.clip(y, 0, h - 1.001)
    x0, y0 = x.astype(int), y.astype(int)
    fx, fy = x - x0, y - y0
    v = (img[y0, x0] * (1 - fx) * (1 - fy) + img[y0, x0 + 1] * fx * (1 - fy)
         + img[y0 + 1, x0] * (1 - fx) * fy + img[y0 + 1, x0 + 1] * fx * fy)
    return v, inside


class Similarity:
    """frame = k R(theta) (p - anchor) + origin, p in the source's full-size pixels, frame in fractions of the width."""

    def __init__(self, k, theta, anchor, origin):
        self.k, self.theta = k, theta
        self.anchor = np.asarray(anchor, dtype=float)
        self.origin = np.asarray(origin, dtype=float)

    def to_frame(self, p):
        c, s = math.cos(self.theta), math.sin(self.theta)
        d = np.asarray(p, dtype=float) - self.anchor
        return self.origin + self.k * np.array([c * d[0] - s * d[1], s * d[0] + c * d[1]])

    def source_coords(self, u, v, width, shrink):
        """Pixel positions in the source resized by `shrink`, for frame pixels (u, v) of a frame `width` px across."""
        c, s = math.cos(self.theta), math.sin(self.theta)
        dx, dy = u / width - self.origin[0], v / width - self.origin[1]
        x = (c * dx + s * dy) / self.k + self.anchor[0]
        y = (-s * dx + c * dy) / self.k + self.anchor[1]
        return x * shrink, y * shrink

    def as_dict(self):
        return {"frameWidthsPerSourcePixel": self.k, "rotationDeg": math.degrees(self.theta),
                "sourceAnchor": self.anchor.tolist(), "frameAnchor": self.origin.tolist()}


def frame_grid(width):
    height = int(width * ASPECT)
    u, v = np.meshgrid(np.arange(width, dtype=np.float32) + 0.5, np.arange(height, dtype=np.float32) + 0.5)
    return u, v


def warp(img, sim, shrink, width, grid=None):
    """A 2-D source (already resized by `shrink`) laid on the frame at `width` px across; (values, inside)."""
    u, v = grid if grid is not None else frame_grid(width)
    x, y = sim.source_coords(u, v, width, shrink)
    return sample(img, x, y)


def bin_to(a, width=OUT_W, height=OUT_H):
    """Mean of blocks: a frame array to the layers' 512 x 240 (the extra rows at the bottom are dropped)."""
    f = a.shape[1] // width
    a = a[: height * f, : width * f]
    return a.reshape(height, f, width, f).mean(axis=(1, 3))


def save_layer(array, path):
    Image.fromarray(np.clip(np.round(array), 0, 255).astype(np.uint8), "L").save(path)


def load_layer(name, directory=None):
    path = os.path.join(directory or PICTURE, name + ".png")
    return np.asarray(Image.open(path), dtype=np.float32)


def kpc_per_pixel(width=OUT_W):
    return FRAME["kpcAcross"] / width
