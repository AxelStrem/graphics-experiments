"""Puts tools/variant_gallery.gd's frames together into the network variants' gallery.

    python variant_sheet.py [--frames data/_gallery] [--out Screenshots/neural_impostor_variants]

Per prop, from <frames>/<prop>/<look>.png (a row of 6 shots):
    gallery_<prop>.jpg   a row per look, labelled, the prop itself ("mesh") first;
    time_<prop>.jpg      the looks that move with time, 6 frames 1.5 s apart.
And for all props:
    overview.jpg         the close shot (the row's last) of every look, a column per prop;
    metrics.md           the trained variants' validation metrics from net.json, a side
                         note to the pictures (README, "Network variants").
JPEG, quality 90: the gallery is for looking at, and as PNG it would be tens of MB.

--looks and --props choose other rows and props: the vertex/pixel split's gallery is
    python variant_sheet.py --looks base,w32,vnet_n16_k8,... --out Screenshots/neural_impostor_vnet
where a vnet_<config> row is labelled from its configuration, and metrics.md then lists
the looks given, from their weights roots.
"""
import argparse
import json
import os

import sys

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
EXPERIMENT = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(EXPERIMENT, "train"))
import vnet  # noqa: E402
ROOT = os.path.dirname(os.path.dirname(EXPERIMENT))
# variant_gallery.gd's looks, in its order, with what each one is.
LOOKS = [
    ("mesh", "the prop itself"),
    ("base", "the base net: relu, 64 x 3"),
    ("silu", "silu"),
    ("abs", "|x|"),
    ("tri", "triangle wave"),
    ("quant", "relu in steps of 1/4"),
    ("sine", "SIREN, raw ray"),
    ("hifreq", "10 position octaves"),
    ("lofreq", "1 octave, none of d"),
    ("viewfreq", "6 direction octaves"),
    ("twoplane", "two-plane ray"),
    ("spherical", "spherical ray"),
    ("tiny", "16 wide x 6 deep"),
    ("extra_time", "turn input <- time"),
    ("extra_world", "turn input <- world"),
    ("warp", "base, freqs x (1 + 0.3 sin t)"),
    ("rquant", "base, relu in steps of 1/2"),
]
PROPS = ["EA04_Prop_Barrel_01a", "EA04_Prop_Skull_01a", "EA04_Animal_Bird_01a"]
# Looks variant_gallery.gd knows beside LOOKS, with their weights roots.
EXTRA_NOTES = {"w32": "relu, 32 x 3"}


def note_of(name):
    """A look's label: LOOKS's, or one made from a vnet_<config> name."""
    notes = dict(LOOKS)
    if name in notes:
        return notes[name]
    if name in EXTRA_NOTES:
        return EXTRA_NOTES[name]
    if name.startswith("vnet_"):
        # variant_gallery.gd's suffixes, in order: @<cells>, ~<offset gain>, +grid.
        rest, _, grid = name[len("vnet_"):].partition("+")
        rest, _, gain = rest.partition("~")
        cfg, _, drawn = rest.partition("@")
        c = vnet.config(cfg)
        extra = (", offsets x%s" % gain if gain else "") + (", cells drawn" if grid else "")
        if drawn:
            return "trained on grid %d, drawn on %s%s" % (c["n"], drawn, extra)
        if c["o"] and not gain:
            extra = ", offsets" + extra
        return "grid %d, %d varyings, pixel %d x %d%s%s" % (c["n"], c["k"], c["p"], c["l"],
                                                            ", no sin/cos" if c["f"] == 0 else "", extra)
    return ""


VNET_ROOT = os.path.join(EXPERIMENT, "weights_vnet")


def weights_root(name):
    if name == "base":
        return os.path.join(EXPERIMENT, "weights")
    if name == "w32":
        return os.path.join(EXPERIMENT, "weights_w32")
    if name.startswith("vnet_"):
        return os.path.join(VNET_ROOT, name[len("vnet_"):].partition("+")[0].partition("~")[0].partition("@")[0])
    return os.path.join(EXPERIMENT, "weights_variants", name)
LABEL_W = 220


def label(h, name, note):
    img = np.full((h, LABEL_W, 3), 32, np.uint8)
    # OpenCV's Hershey font has no "@".
    cv2.putText(img, name.replace("@", " on "), (10, h // 2 - 4), cv2.FONT_HERSHEY_SIMPLEX, 0.75, (255, 255, 255), 2, cv2.LINE_AA)
    cv2.putText(img, note, (10, h // 2 + 22), cv2.FONT_HERSHEY_SIMPLEX, 0.42, (200, 200, 200), 1, cv2.LINE_AA)
    return img


def read(path):
    img = cv2.imread(path, cv2.IMREAD_COLOR)
    if img is None:
        raise IOError("cannot read " + path)
    return img


def save(path, img):
    cv2.imwrite(path, img, [cv2.IMWRITE_JPEG_QUALITY, 90])
    print("wrote %s (%d x %d)" % (os.path.relpath(path, ROOT), img.shape[1], img.shape[0]))


def main():
    global VNET_ROOT, LABEL_W
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--frames", default=os.path.join(EXPERIMENT, "data", "_gallery"))
    ap.add_argument("--out", default=os.path.join(ROOT, "Screenshots", "neural_impostor_variants"))
    ap.add_argument("--looks", default="", help="rows after mesh, comma-separated; default the variants'")
    ap.add_argument("--props", default=",".join(PROPS))
    ap.add_argument("--vnet-root", default="", help="the vnet_<config> looks' weights root, for metrics.md")
    ap.add_argument("--label-width", type=int, default=LABEL_W, help="pixels of the label column, for long look names")
    a = ap.parse_args()
    LABEL_W = a.label_width
    if a.vnet_root:
        VNET_ROOT = a.vnet_root
    os.makedirs(a.out, exist_ok=True)
    looks = [(n, note_of(n)) for n in ["mesh"] + a.looks.split(",")] if a.looks else LOOKS
    props = a.props.split(",")
    overview_cols = []
    for prop in props:
        rows, trows, closes = [], [], []
        for name, note in looks:
            path = os.path.join(a.frames, prop, name + ".png")
            if not os.path.isfile(path):
                print("missing %s" % os.path.relpath(path, ROOT))
                continue
            row = read(path)
            rows.append(np.hstack([label(row.shape[0], name, note), row]))
            frame_w = row.shape[1] // 6
            closes.append((name, note, row[:, -frame_w:]))
            tpath = os.path.join(a.frames, prop, name + "_time.png")
            if os.path.isfile(tpath):
                t = read(tpath)
                trows.append(np.hstack([label(t.shape[0], name, note), t]))
        if rows:
            save(os.path.join(a.out, "gallery_%s.jpg" % prop), np.vstack(rows))
        if trows:
            save(os.path.join(a.out, "time_%s.jpg" % prop), np.vstack(trows))
        overview_cols.append(closes)
    # The overview: a row per look, the close shot of each prop.
    names = [n for n, _ in looks if all(any(c[0] == n for c in col) for col in overview_cols)]
    if overview_cols and names:
        rows = []
        for name in names:
            note = dict(looks)[name]
            cells = [next(c[2] for c in col if c[0] == name) for col in overview_cols]
            rows.append(np.hstack([label(cells[0].shape[0], name, note)] + cells))
        save(os.path.join(a.out, "overview.jpg"), np.vstack(rows))
    # A look drawn on another grid ("@"), at another gain ("~") or with its cells ("+") is
    # its net's metrics again: left out.
    names = [n for n, _ in looks if n != "mesh" and not any(ch in n for ch in "@~+")] if a.looks else None
    write_metrics(os.path.join(a.out, "metrics.md"), props, names)


def write_metrics(path, props=PROPS, names=None):
    """The validation metrics of each trained variant and the base net, per mesh; or of
    the looks `names`, from their weights roots."""
    lines = ["| variant | mesh | params | IoU | albedo dB | normal deg | depth | orbit jump |",
             "|---|---|---|---|---|---|---|---|"]
    if names:
        roots = [(n, weights_root(n)) for n in names]
    else:
        roots = [("base", os.path.join(EXPERIMENT, "weights"))]
        vroot = os.path.join(EXPERIMENT, "weights_variants")
        if os.path.isdir(vroot):
            roots += [(v, os.path.join(vroot, v)) for v in sorted(os.listdir(vroot))]
    for name, root in roots:
        for prop in props:
            folder = os.path.join(root, prop + "_" + prop)
            nj_path = os.path.join(folder, "net.json")
            if not os.path.isfile(nj_path):
                continue
            nj = json.load(open(nj_path))
            v = nj["val"]
            lines.append("| %s | %s | %d | %.3f | %.2f | %.1f | %.3f | x%.1f |" % (
                name, prop, nj["params"], v["alpha_iou"], v["albedo_psnr"], v["normal_deg"],
                v["depth_mae"], v.get("orbit_jump", 0.0)))
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote %s" % os.path.relpath(path, ROOT))


if __name__ == "__main__":
    main()
