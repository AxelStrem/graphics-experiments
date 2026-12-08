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
"""
import argparse
import json
import os

import cv2
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
EXPERIMENT = os.path.dirname(HERE)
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
LABEL_W = 220


def label(h, name, note):
    img = np.full((h, LABEL_W, 3), 32, np.uint8)
    cv2.putText(img, name, (10, h // 2 - 4), cv2.FONT_HERSHEY_SIMPLEX, 0.75, (255, 255, 255), 2, cv2.LINE_AA)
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
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--frames", default=os.path.join(EXPERIMENT, "data", "_gallery"))
    ap.add_argument("--out", default=os.path.join(ROOT, "Screenshots", "neural_impostor_variants"))
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    overview_cols = []
    for prop in PROPS:
        rows, trows, closes = [], [], []
        for name, note in LOOKS:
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
    names = [n for n, _ in LOOKS if all(any(c[0] == n for c in col) for col in overview_cols)]
    if overview_cols and names:
        rows = []
        for name in names:
            note = dict(LOOKS)[name]
            cells = [next(c[2] for c in col if c[0] == name) for col in overview_cols]
            rows.append(np.hstack([label(cells[0].shape[0], name, note)] + cells))
        save(os.path.join(a.out, "overview.jpg"), np.vstack(rows))
    write_metrics(os.path.join(a.out, "metrics.md"))


def write_metrics(path):
    """The validation metrics of each trained variant and the base net, per mesh."""
    lines = ["| variant | mesh | params | IoU | albedo dB | normal deg | depth | orbit jump |",
             "|---|---|---|---|---|---|---|---|"]
    roots = [("base", os.path.join(EXPERIMENT, "weights"))]
    vroot = os.path.join(EXPERIMENT, "weights_variants")
    if os.path.isdir(vroot):
        roots += [(v, os.path.join(vroot, v)) for v in sorted(os.listdir(vroot))]
    for name, root in roots:
        for prop in PROPS:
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
