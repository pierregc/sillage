"""The picture's frame (picture/frame.json): heic2414a, 49.0 kpc across, north 11.9 degrees right of vertical, east
to the left. Positions on the picture are fractions of its width, x right and y down, as marks.json has them.
Sky offsets are kiloparsecs west and north of a point; position angles are degrees from north through east.
earth-view.json is the same frame as a match view for a scene whose axes are the sky's: x west, y north, z to Earth."""
import json, math, os

HERE = os.path.dirname(os.path.abspath(__file__))
FRAME = json.load(open(os.path.join(HERE, "..", "picture", "frame.json")))
KPC = FRAME["kpcAcross"]
TURN = math.radians(FRAME["northRightOfVerticalDeg"])
ASPECT = FRAME["height"] / FRAME["width"]
NUCLEI = FRAME["nuclei"]


def place(west, north, at=(0.0, 0.0)):
    """Where a sky offset in kpc from the point `at` lands on the picture."""
    c, s = math.cos(TURN), math.sin(TURN)
    return (at[0] + (c * west + s * north) / KPC, at[1] + (s * west - c * north) / KPC)


def sky(x, y, at=(0.0, 0.0)):
    """The sky offset in kpc (west, north) of a picture position from the point `at`."""
    c, s = math.cos(TURN), math.sin(TURN)
    dx, dy = (x - at[0]) * KPC, (y - at[1]) * KPC
    return (c * dx + s * dy, s * dx - c * dy)


def direction(pa):
    """The unit step on the picture (x right, y down) along a position angle."""
    a = math.radians(pa)
    return place(-math.sin(a) * KPC, math.cos(a) * KPC)


def position_angle(dx, dy):
    """The position angle of a step on the picture."""
    west, north = sky(dx, dy)
    return math.degrees(math.atan2(-west, north)) % 360
