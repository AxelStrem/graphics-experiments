"""Generates the per-piece dither ranks of the palette tetromino mosaic.

    python Experiments/Tetromino/tools/gen_ranks.py [--tiling Experiments/Tetromino/tetromino_tiling.glslinc]
        [--sigma 1.5] [--seed 3] [--out Experiments/Tetromino/palette/tetromino_ranks.glslinc]

Reads the tiling that gen_tiling.py wrote, and gives each of its pieces a rank, 0 to
pieces - 1, so that pieces close to each other get ranks far apart: an ordered dither
matrix over pieces rather than pixels, like a Bayer or blue-noise matrix. A piece whose
colour lies a fraction t of the way between two palette colours takes the second one when
t is above its rank / pieces, so a flat area at t = 0.5 comes out as an even scatter of
whole pieces of either colour rather than clumps.

The ranks are found the progressive void-and-cluster way: each piece repels the others
by a Gaussian of the distance between their centres, on the torus. The first piece is
picked at random, and each next rank goes to the unranked piece in the largest void,
i.e. with the least repulsion from the pieces ranked so far. Every prefix of the order is
then spread out evenly, so every threshold gives an even pattern.

Writes one byte per cell (the rank of the cell's piece), four to a uint, in row order as
TILING is. The tiling must have at most 256 pieces.
"""

import argparse
import math
import random
import re
import sys
from pathlib import Path


def read_tiling(path):
    """Returns (n, shapes, grid): grid[y][x] = (shape, cell index), shapes the 19 offset lists."""
    text = Path(path).read_text(encoding="utf-8")
    n = int(re.search(r"const int TILING_SIZE = (\d+);", text).group(1))
    cells_src = re.search(r"TETROMINO_CELLS\[76\] = ivec2\[\]\((.*?)\);", text, re.S).group(1)
    offsets = [(int(a), int(b)) for a, b in re.findall(r"ivec2\((-?\d+), (-?\d+)\)", cells_src)]
    shapes = [offsets[i:i + 4] for i in range(0, 76, 4)]
    words_src = re.search(r"const uint TILING\[\d+\] = uint\[\]\((.*?)\);", text, re.S).group(1)
    words = [int(w, 16) for w in re.findall(r"0x([0-9a-f]+)u", words_src)]
    cells = [(w >> (8 * i)) & 0xff for w in words for i in range(4)]
    if len(cells) != n * n:
        sys.exit("the tiling has %d cells, expected %d" % (len(cells), n * n))
    grid = [[(cells[y * n + x] & 31, cells[y * n + x] >> 5) for x in range(n)] for y in range(n)]
    return n, shapes, grid


def pieces_of(n, shapes, grid):
    """Returns (anchor per piece, piece id per cell, centre per piece), anchors wrapped to the torus."""
    ids = {}
    piece_of = [[0] * n for _ in range(n)]
    centres = []
    for y in range(n):
        for x in range(n):
            s, k = grid[y][x]
            ox, oy = shapes[s][k]
            anchor = ((x - ox) % n, (y - oy) % n)
            if anchor not in ids:
                ids[anchor] = len(ids)
                mx = sum(dx for dx, _ in shapes[s]) / 4.0
                my = sum(dy for _, dy in shapes[s]) / 4.0
                # Centre of the piece's cells, the cell centres being at +0.5.
                centres.append(((anchor[0] + mx + 0.5) % n, (anchor[1] + my + 0.5) % n))
            piece_of[y][x] = ids[anchor]
    return piece_of, centres


def torus_d2(a, b, n):
    dx = abs(a[0] - b[0])
    dy = abs(a[1] - b[1])
    dx = min(dx, n - dx)
    dy = min(dy, n - dy)
    return dx * dx + dy * dy


def rank(centres, n, sigma, rng):
    count = len(centres)
    weight = [[math.exp(-torus_d2(a, b, n) / (2.0 * sigma * sigma)) for b in centres] for a in centres]
    energy = [0.0] * count
    ranks = [None] * count
    order = list(range(count))
    rng.shuffle(order)  # breaks ties at random, but reproducibly
    for r in range(count):
        best = min((i for i in order if ranks[i] is None), key=lambda i: energy[i])
        ranks[best] = r
        for i in range(count):
            energy[i] += weight[best][i]
    return ranks


def neighbour_pairs(n, piece_of):
    pairs = set()
    for y in range(n):
        for x in range(n):
            a = piece_of[y][x]
            for b in (piece_of[y][(x + 1) % n], piece_of[(y + 1) % n][x]):
                if a != b:
                    pairs.add((min(a, b), max(a, b)))
    return pairs


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--tiling", default="Experiments/Tetromino/tetromino_tiling.glslinc")
    parser.add_argument("--sigma", type=float, default=1.5,
                        help="reach of a piece's repulsion, in cells (pieces are about 2 cells apart)")
    parser.add_argument("--seed", type=int, default=3)
    parser.add_argument("--out", default="Experiments/Tetromino/palette/tetromino_ranks.glslinc")
    args = parser.parse_args()

    n, shapes, grid = read_tiling(args.tiling)
    piece_of, centres = pieces_of(n, shapes, grid)
    if len(centres) > 256:
        sys.exit("%d pieces: the ranks are bytes, at most 256" % len(centres))
    ranks = rank(centres, n, args.sigma, random.Random(args.seed))
    # Spread to 0..255 when there are fewer than 256 pieces, so the shader reads rank / 256.
    count = len(centres)
    scaled = [r * 256 // count for r in ranks]

    # How well neighbours are kept apart: the mean rank difference of touching pieces, against
    # count / 3 for ranks dealt at random.
    pairs = neighbour_pairs(n, piece_of)
    mean_diff = sum(abs(ranks[a] - ranks[b]) for a, b in pairs) / len(pairs)

    cells = [scaled[piece_of[y][x]] for y in range(n) for x in range(n)]
    words = [cells[i] | cells[i + 1] << 8 | cells[i + 2] << 16 | cells[i + 3] << 24
             for i in range(0, len(cells), 4)]
    lines = [
        "// Generated by Experiments/Tetromino/tools/gen_ranks.py --sigma %g --seed %d. Do not edit." % (args.sigma, args.seed),
        "// Dither ranks of the %d pieces of %s: per cell, row by row as TILING," % (count, Path(args.tiling).name),
        "// the rank of the cell's piece scaled to 0..255, one byte each, four to a uint.",
        "// Touching pieces differ in rank by %.1f on average (%.1f for random ranks)." % (mean_diff, count / 3.0),
        "",
        "const uint PIECE_RANKS[%d] = uint[](" % len(words),
    ]
    per_line = 8
    lines.append(",\n".join("\t" + ", ".join("0x%08xu" % w for w in words[i:i + per_line])
                            for i in range(0, len(words), per_line)))
    lines.append(");")
    lines.append("")
    Path(args.out).parent.mkdir(parents=True, exist_ok=True)
    Path(args.out).write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print("wrote %s: %d pieces, touching pieces differ in rank by %.1f on average (random: %.1f)" % (
        args.out, count, mean_diff, count / 3.0))


if __name__ == "__main__":
    main()
