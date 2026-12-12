#!/usr/bin/env python3
"""Every target of the NGC 2207 / IC 2163 judges in numbers, with its source (#555).

    picture_targets.py [layers dir]

Reads frame.json, arms.json, zones.json, hii.json and registration.json in the layers directory (default ../picture) and
writes targets.json there: the published targets (epic #554, Struck et al. 2005), what picture_arms.py and picture_zones.py
measured, where the two disagree, and Struck's 34 features marked take (measurable on a simulation's particles), frame
(measurable on a rendered image) or out (beyond a stellar N-body with sticky gas)."""
import json
import math
import os
import sys

import numpy as np

import picture_common as pc

STRUCK = [
    (1, "both", "Distance 35 Mpc, 1 arcsec = 170 pc", "frame", "fixes the kpc scale of the rendered view (49.0 kpc across); nothing to measure"),
    (2, "both", "Luminosity ratio IC 2163 / NGC 2207: 0.6 in the near infrared, 0.3 in B", "take", "summed light of each galaxy's visible particles in two bands"),
    (3, "both", "Isophotal major radius R25: 91 arcsec (IC 2163, with part of the tail) and 130 arcsec (NGC 2207)", "frame", "isophote radius on a rendered image at the picture's brightness scale"),
    (4, "both", "Systemic velocities 2765 and 2745 km/s", "take", "line-of-sight velocity of the two centres, 20 km/s apart"),
    (5, "both", "Near sides: N by NW for IC 2163, between N and NE for NGC 2207", "take", "sign of each disk normal's component towards the observer"),
    (6, "both", "Separation of the centres 85 arcsec", "take", "projected distance of the two centres"),
    (7, "both", "Global star formation rate over HI mass typical of non-interacting spirals", "out", "needs a star formation law and HI mass; the sticky gas has neither"),
    (8, "both", "Widespread HI velocity dispersion of 30 to 50 km/s", "out", "HI thermodynamics, not a property of sticky particles"),
    (9, "both", "CO in both disks, more in IC 2163, not on massive HI clouds", "out", "molecular gas is not modelled"),
    (10, "IC 2163", "Central eye-shaped oval, projected major axis 43 arcsec", "take", "moment ellipse of IC 2163's stars projected on the sky"),
    (11, "IC 2163", "Enhanced emission from the ocular rim", "frame", "brightness along the rim in a rendered image"),
    (12, "IC 2163", "Major axis position angle: photometric 128 degrees (eye), HI kinematic 65", "take", "photometric angle from the stars' ellipse, kinematic angle from the line-of-sight velocity field"),
    (13, "IC 2163", "Two tidal arms on opposite sides of the nucleus", "take", "two arms in the angular Fourier spectrum of the disk's particles"),
    (14, "IC 2163", "Streaming motions of 100 km/s on the tail and around the eye", "take", "line-of-sight velocities of the tail's and the eye's particles"),
    (15, "IC 2163", "Mean velocity nearly constant along the tail's outer extension", "take", "mean velocity along the tail's particles"),
    (16, "IC 2163", "Stellar arm contrast of the tail large compared with normal arms", "take", "surface density across the tail against the disk's arms"),
    (17, "IC 2163", "Nearly circular spiral arms inside the eye", "take", "arms of the inner 3 kpc in the angular spectrum, if the resolution allows"),
    (18, "IC 2163", "Long parallel dust filaments on the tail", "frame", "dust is drawn by the look, not simulated"),
    (19, "IC 2163", "CO brightest at the centre and on the oval's rim", "out", "molecular gas is not modelled"),
    (20, "NGC 2207", "Two long grand-design spirals dominate the disk", "take", "m = 2 in the angular spectrum and two long arms in the particles"),
    (21, "NGC 2207", "HI in the main disk a broad clumpy ring, broken in the south", "take", "gas particles' radial profile (hole at the centre) and azimuthal gap; HI itself is not separate"),
    (22, "NGC 2207", "Large elliptical HI feature 220 arcsec to the S/SE of the nucleus", "take", "gas particles' pool to the south-east, about 37 kpc, beyond the picture's frame"),
    (23, "NGC 2207", "Major axis position angle: photometric 110 (disk), HI kinematic 150 to 177 growing with radius, 160 for the S/SE pool", "take", "ellipse of the stars, velocity field of the gas"),
    (24, "NGC 2207", "Global S-shaped distortion of the HI velocity field (warp)", "take", "line-of-sight velocity field of the gas particles"),
    (25, "NGC 2207", "Radio continuum enhanced on the companion side of the outer disk", "out", "no cosmic rays or magnetic fields"),
    (26, "NGC 2207", "CO not on the nucleus, mostly halfway to the HI ring, brightest 24 arcsec NW", "out", "molecular gas is not modelled"),
    (27, "both", "Star forming regions: normal luminosity-size distribution and luminosity function, SSCs weighted to massive clusters", "out", "no cluster luminosity function; only the blue knots' count and place are on the picture (frame)"),
    (28, "both", "Massive HI clouds (1e8 solar masses) not tied to stellar clumps", "out", "no separate HI clouds"),
    (29, "both", "Widely distributed young star clusters and super star clusters, on arm segments and the eye's rim", "frame", "blue knots' count, place and share of the light in a rendered image"),
    (30, "IC 2163", "Nucleus not detected in radio continuum", "out", "no radio emission"),
    (31, "NGC 2207", "Chaotic network of dust spirals in the nuclear region", "frame", "dust is drawn by the look"),
    (32, "NGC 2207", "Parallel knotty dust filaments across the width of the arm backlit by IC 2163", "frame", "depends on the arm lying in front of IC 2163 (take) and on the look's dust"),
    (33, "NGC 2207", "Unusually luminous star forming region on the outer western arm (Region i)", "out", "one region's Halpha and radio luminosity"),
    (34, "NGC 2207", "Nucleus not the brightest radio continuum source", "out", "no radio emission"),
]


def load(directory, name):
    return json.load(open(os.path.join(directory, name)))


def row(id_, what, value, unit, source, note=None, measured=None):
    r = {"id": id_, "what": what, "value": value, "unit": unit, "source": source}
    if note:
        r["note"] = note
    if measured is not None:
        r["measuredOnPicture"] = measured
    return r


def main(argv):
    d = argv[0] if argv else pc.PICTURE
    frame, arms = pc.FRAME, load(d, "arms.json")
    zones, reg, hii = load(d, "zones.json"), load(d, "registration.json"), load(d, "hii.json")
    kpc = frame["kpcAcross"]
    n, i = np.array(frame["nuclei"]["ngc2207"]), np.array(frame["nuclei"]["ic2163"])
    sep_kpc = float(math.hypot(*pc_sky(n, i)))
    ng, ic = arms["ngc2207"], arms["ic2163"]
    arm_list = list(ng["arms"].values())
    mean = lambda key: round(float(np.mean([a[key] for a in arm_list])), 1)
    contrasts = {"dust": [], "light": []}
    widths = []
    for a in arm_list:
        for r0, c in a["contrast"].items():
            if 6 <= float(r0) <= 10:
                for k in contrasts:
                    if c[k]["ratio"]:
                        contrasts[k].append(c[k]["ratio"])
        for r0, w in a["widthAcross"].items():
            if w["dustFwhmKpc"]:
                widths.append(w["dustFwhmKpc"])
    zone = {z["name"]: z for z in zones["zones"]}
    spec = ng["spectra"]
    outer = spec[[k for k in spec if k.startswith("6-")][0]]
    t = []
    t.append(row("frame.width", "Frame of heic2414a", {"kpcAcross": kpc, "arcminAcross": frame["arcminAcross"], "distanceMpc": 35, "kpcPerArcsec": 0.170}, "", "epic #554; Struck et al. 2005 Table 1 item 1"))
    t.append(row("nuclei.separation", "Distance between the two nuclei", {"arcsec": 85, "kpc": 14.5}, "", "epic #554; Struck Table 1 item 6",
                 "the marks of frame.json are 14.1 kpc (83 arcsec) apart", {"kpc": round(sep_kpc, 2), "arcsec": round(sep_kpc / 0.170, 1)}))
    t.append(row("nuclei.positionAngle", "Position angle of IC 2163 from NGC 2207", {"deg": "east, about 98"}, "", "epic #554 (IC 2163 east)", None,
                 {"deg": arms["bridge"]["positionAngleOfIC2163FromNGC2207Deg"]}))
    t.append(row("disk.inclination", "Inclination of NGC 2207 and IC 2163", {"ngc2207": 35, "ic2163": 40}, "deg", "Struck 2005 (via frame.json)"))
    t.append(row("disk.lineOfNodes", "Line of nodes used to deproject", {"ngc2207": 140, "ic2163": 65}, "deg", "frame.json; Struck Table 1 item 12 and 23",
                 "NGC 2207's photometric angle is 110, its HI kinematic angle 150 to 177: the disk is warped"))
    t.append(row("disk.nearSide", "Side nearest us", {"ngc2207": "N to NE", "ic2163": "N by NW"}, "", "Struck Table 1 item 5"))
    t.append(row("disk.sense", "Sense of rotation on the picture", {"ngc2207": "clockwise", "ic2163": "counter-clockwise"}, "", "epic #554; checked in the note against Struck and Poitras et al.",
                 "traced arms wind counter-clockwise outward on NGC 2207 and clockwise outward on IC 2163, the trailing sense for these turns",
                 {"ngc2207": ng["arms"]["ngc2207-arm1"]["sense"], "ic2163": "clockwise outward (eyelids and tail, by eye and by the spiral search)"}))
    t.append(row("ngc2207.armCount", "Arms of NGC 2207", "two long grand-design arms", "", "Struck Table 1 item 20", None,
                 {"tracedArms": ng["tracedArms"], "ringFourierM2": outer["ringFourierAmplitudeByM"]["2"], "nextStrongestM": max((v, k) for k, v in outer["ringFourierAmplitudeByM"].items() if k != "2")[1],
                  "nextStrongestAmplitude": max(v for k, v in outer["ringFourierAmplitudeByM"].items() if k != "2"), "radiiKpc": [6.0, ng["completeRingsToKpc"]],
                  "note": "m = 2 dominates; the third traced arm is a shorter inner or outer piece"}))
    t.append(row("ngc2207.pitch", "Pitch angle of NGC 2207's arms (logarithmic spiral)", None, "deg", "measured", None,
                 {"perArm": {k: round(a["pitchDeg"], 1) for k, a in ng["arms"].items()}, "mean": mean("pitchDeg"),
                  "ringTransformM2OuterDisk": outer["logSpiralTransformByM"]["2"]["pitchDeg"]}))
    t.append(row("ngc2207.extent", "Where NGC 2207's arms start and end", {"published": "out to 130 arcsec (22 kpc)"}, "", "epic #554; Struck Table 1 item 3 and 20",
                 "the frame cuts the disk beyond about 12 to 17 kpc, so the picture shows the arms only out to about 16 kpc",
                 {k: {"rKpc": [a["rStartKpc"], a["rEndKpc"]], "rArcsec": [a["rStartArcsec"], a["rEndArcsec"]], "turns": a["turns"]} for k, a in ng["arms"].items()}))
    t.append(row("ngc2207.armWidth", "Width across NGC 2207's arms (FWHM of the dust)", {"median": round(float(np.median(widths)), 2), "min": min(widths), "max": max(widths)}, "kpc", "measured", "from 4 to 12 kpc; the clumps make single values scatter"))
    t.append(row("ngc2207.armContrast", "Arm to inter-arm contrast, 6 to 10 kpc (median of the traced arms)", {"dust": round(float(np.median(contrasts["dust"])), 2), "hubbleLight": round(float(np.median(contrasts["light"])), 2)}, "ratio", "measured", "an estimate: the inter-arm is the ring's median away from every traced arm"))
    t.append(row("ngc2207.core", "NGC 2207's core colour", zone["core NGC 2207"]["meanColourLinearRGB"], "linear rgb, brightest channel 1", "measured (picture_zones.py)", "a pale cream"))
    prof = zones["profiles"]
    t.append(row("ngc2207.profile", "Radial profile of NGC 2207", {"hubbleScaleLengthKpc": prof["ngc2207"]["hubbleScaleLengthKpc"], "fitRangeKpc": prof["ngc2207"]["scaleLengthFitRangeKpc"]}, "", "measured",
                 "full profiles in zones.json; the dust peaks at the centre, dips near 2.3 kpc, rises to a ring at 4 to 5 kpc and again at 7 to 10 kpc, so MIRI shows no central hole where Struck's HI does"))
    t.append(row("ic2163.eye", "IC 2163's eye-shaped oval: long axis, position angle", {"arcsec": 43, "kpc": 7.3, "paDeg": 128}, "", "Struck Table 1 items 10 and 12", "the ellipse through the two eyelids' ridges is larger and turned the other way: see the note",
                 {"longAxisKpc": ic["eye"]["longAxisKpc"], "longAxisArcsec": ic["eye"]["longAxisArcsec"], "axisRatio": ic["eye"]["axisRatio"], "paDeg": ic["eye"]["positionAngleDeg"]}))
    t.append(row("ic2163.tail", "IC 2163's tail to the east", {"arcsec": "at least 90 (optical)", "kpc": "at least 15"}, "", "epic #554; Struck Table 1 footnote h", "the picture's tail ends 14 kpc from the nucleus where the frame's edge is near",
                 {"tipFromNucleusKpc": ic["tail"]["tipFromNucleusKpc"], "tipFromNucleusArcsec": ic["tail"]["tipFromNucleusArcsec"], "centreLineKpc": ic["tail"]["centreLineLengthKpc"],
                  "widthBetweenEdgesKpc": ic["tail"]["widthBetweenEdgesKpc"], "lightFwhmAcrossKpc": ic["tail"]["lightFwhmAcrossKpc"],
                  "positionAngleOfTipFromNucleusDeg": ic["tail"]["tipPositionAngleFromNucleusDeg"], "positionAngleOfOuterTailDeg": ic["tail"]["tailDirectionPositionAngleDeg"]}))
    b = arms["bridge"]
    t.append(row("bridge", "Bridge between IC 2163 and NGC 2207", "a bridge towards NGC 2207", "", "epic #554", "seen in the dust (and as the arms' overlap), faint in Hubble's starlight",
                 {"dustMedianBetween": b["dustMedianBetween"], "dustMinBetween": b["dustMinBetweenKpc3"], "dustMedianOfLayer": b["dustMedianOfCoveredLayer"],
                  "lightMedianBetween": b["lightMedianBetween"], "lightMinBetween": b["lightMinBetween"], "unit": "layer grey levels"}))
    t.append(row("armInFront", "NGC 2207's arm seen across IC 2163", "arm backlit by IC 2163, dark dust filaments", "", "Struck Table 2 item 32",
                 None, {"zone": "arm of NGC 2207 across IC 2163", "shareOfLitBody": zone["arm of NGC 2207 across IC 2163"]["shareOfLitBody"],
                        "colour": zone["arm of NGC 2207 across IC 2163"]["meanColourLinearRGB"]}))
    lr = zones["luminosityRatioIC2163OverNGC2207"]
    t.append(row("luminosityRatio", "Luminosity ratio IC 2163 / NGC 2207", {"nearInfrared": 0.6, "B": 0.3}, "", "Struck Table 1 item 2",
                 "the picture gives more IC 2163 light than the published ratios: the frame cuts NGC 2207's outer disk, Webb's pink adds to every channel and IC 2163's side includes NGC's overlapping arm", lr))
    t.append(row("colour.bodies", "Colour of the bodies in linear light", {"redShare": 0.75, "red": [1.0, 0.34, 0.27], "blueClustersShare": 0.02}, "rgb, brightest channel 1", "epic #554",
                 "measured: the arms' red zone and the share of lit pixels where blue exceeds red",
                 {"armsRed": zone["arms red"]["meanColourLinearRGB"], "armsRedShareOfLitBody": zone["arms red"]["shareOfLitBody"],
                  "litPixelsMean": zones["litPixels"]["meanColourLinearRGB"], "shareBlueDominantOfLit": zones["litPixels"]["shareBlueDominant"]}))
    t.append(row("zones", "Colour zones: share of the lit body, mean colour in linear light (brightest channel 1), mean luminance", {z["name"]: {"share": z["shareOfLitBody"], "rgb": z["meanColourLinearRGB"], "luminance": z["meanLuminanceLinear"]} for z in zones["zones"]}, "", "measured (picture_zones.py)"))
    t.append(row("photoRuler", "Photo ruler on heic2414a", zones["photoRuler"], "", "measured (scripts/photo-ruler.py)"))
    t.append(row("hii", "Star forming knots", {"count": hii["count"], "source": hii["source"]}, "", "measured (picture_layers.py)", "Poitras et al. 2026 list 1152 complexes (918 analysed); their table is not available with coordinates"))
    t.append(row("registration", "Registration of the Hubble and Webb pictures on heic2414a", {k: {"correlation": v["correlation"], "tileRmsKpc": v["residual"]["tileRmsKpc"], "nucleiShiftKpc": v["residual"]["nucleiShiftKpc"], "pcPerSourcePixel": v["pcPerSourcePixel"]} for k, v in reg["registration"].items()}, "kpc", "measured (picture_layers.py)"))
    struck = [{"n": n_, "galaxy": g, "feature": f, "class": c, "reason": why, "source": "Struck et al. 2005, Table " + ("1" if n_ <= 26 else "2")} for n_, g, f, c, why in STRUCK]
    counts = {c: sum(1 for s in struck if s["class"] == c) for c in ("take", "frame", "out")}
    json.dump({"frame": "heic2414a", "targets": t, "struckFeatures": struck, "struckClassCount": counts}, open(os.path.join(d, "targets.json"), "w"), indent=1)
    print(len(t), "targets", counts)


def pc_sky(n, i):
    import picture_trace as pt
    w, no = pt.sky(n[0], n[1], (float(i[0]), float(i[1])))
    return float(w), float(no)


if __name__ == "__main__":
    main(sys.argv[1:])
