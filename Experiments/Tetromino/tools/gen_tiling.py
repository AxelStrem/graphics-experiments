"""Generates the tetromino tiling the Tetromino post-process tiles the screen with.

    python Experiments/Tetromino/tools/gen_tiling.py [--size 32] [--seed 7] [--out Experiments/Tetromino/tetromino_tiling.glslinc]

Tiles an N x N torus of cells with a random mix of all 19 fixed tetrominoes (the 7 free
shapes in each of their distinct rotations), and writes it as a GLSL include. Because the
patch is a torus, pieces cross its edges like anywhere else, and the shader repeats it
every N cells with no seam.

The search is a randomised depth-first one. It fills the empty cell with the fewest
placements left (counted only over a few candidates, the cells with the most filled
neighbours, to keep it fast), tries those placements in random order, and backtracks when
a placement leaves an empty neighbour that nothing can cover. A run that takes too many
steps restarts with the next seed. The result is checked before it is written: every
cell covered exactly once, every piece a valid shape.
"""

import argparse
import random
import sys
from pathlib import Path

FREE_SHAPES = {
    "I": [(0, 0), (1, 0), (2, 0), (3, 0)],
    "O": [(0, 0), (1, 0), (0, 1), (1, 1)],
    "T": [(0, 0), (1, 0), (2, 0), (1, 1)],
    "S": [(1, 0), (2, 0), (0, 1), (1, 1)],
    "Z": [(0, 0), (1, 0), (1, 1), (2, 1)],
    "J": [(0, 0), (0, 1), (1, 1), (2, 1)],
    "L": [(2, 0), (0, 1), (1, 1), (2, 1)],
}


def normalise(cells):
    """Cells sorted in scan order (y, then x), translated so the first is at (0, 0)."""
    cells = sorted(cells, key=lambda c: (c[1], c[0]))
    ax, ay = cells[0]
    return tuple((x - ax, y - ay) for x, y in cells)


def fixed_shapes():
    """The 19 fixed tetrominoes, each a tuple of 4 offsets from its first cell in scan order."""
    shapes = []
    for name in "IOTSZJL":
        cells = FREE_SHAPES[name]
        for _ in range(4):
            n = normalise(cells)
            if n not in shapes:
                shapes.append(n)
            cells = [(-y, x) for x, y in cells]
    assert len(shapes) == 19, len(shapes)
    return shapes


def tile(n, shapes, rng, max_steps):
    """Returns grid[y][x] = (shape, index of the cell within the shape), or None."""
    grid = [[None] * n for _ in range(n)]
    empty = n * n
    # Every placement covering a cell: (shape, k) puts the shape's cell k on that cell.
    placements = [(s, k) for s in range(len(shapes)) for k in range(4)]

    def cells_of(x, y, s, k):
        ox, oy = shapes[s][k]
        return [((x - ox + dx) % n, (y - oy + dy) % n) for dx, dy in shapes[s]]

    def fits(x, y, s, k):
        return all(grid[cy][cx] is None for cx, cy in cells_of(x, y, s, k))

    def options(x, y):
        return [(s, k) for s, k in placements if fits(x, y, s, k)]

    def filled_neighbours(x, y):
        return sum(grid[(y + dy) % n][(x + dx) % n] is not None
                   for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))

    def pick_cell():
        best_score = -1
        candidates = []
        for y in range(n):
            for x in range(n):
                if grid[y][x] is None:
                    f = filled_neighbours(x, y)
                    if f > best_score:
                        best_score, candidates = f, [(x, y)]
                    elif f == best_score:
                        candidates.append((x, y))
        rng.shuffle(candidates)
        # The fewest remaining options among a handful of the most hemmed-in cells.
        best = None
        for x, y in candidates[:6]:
            opts = options(x, y)
            if best is None or len(opts) < len(best[2]):
                best = (x, y, opts)
        return best

    steps = 0
    stack = []  # (x, y, remaining options, cells placed by the current option)

    def place(x, y, s, k):
        cells = cells_of(x, y, s, k)
        for i, (cx, cy) in enumerate(cells):
            grid[cy][cx] = (s, i)
        return cells

    def unplace(cells):
        for cx, cy in cells:
            grid[cy][cx] = None

    def dead_neighbour(cells):
        for cx, cy in cells:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                nx, ny = (cx + dx) % n, (cy + dy) % n
                if grid[ny][nx] is None and not any(fits(nx, ny, s, k) for s, k in placements):
                    return True
        return False

    x, y, opts = rng.randrange(n), rng.randrange(n), None
    opts = options(x, y)
    rng.shuffle(opts)
    stack.append([x, y, opts, None])
    while stack:
        steps += 1
        if steps > max_steps:
            return None
        frame = stack[-1]
        if frame[3] is not None:
            unplace(frame[3])
            empty += 4
            frame[3] = None
        if not frame[2]:
            stack.pop()
            continue
        s, k = frame[2].pop()
        cells = place(frame[0], frame[1], s, k)
        empty -= 4
        frame[3] = cells
        if empty == 0:
            return grid
        if dead_neighbour(cells):
            continue
        x, y, opts = pick_cell()
        rng.shuffle(opts)
        stack.append([x, y, opts, None])
    return None


def check(grid, n, shapes):
    """Every cell covered once, and each piece's 4 cells agree on its shape and anchor."""
    for y in range(n):
        for x in range(n):
            s, k = grid[y][x]
            ox, oy = shapes[s][k]
            ax, ay = x - ox, y - oy
            for i, (dx, dy) in enumerate(shapes[s]):
                if grid[(ay + dy) % n][(ax + dx) % n] != (s, i):
                    return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--size", type=int, default=32)
    parser.add_argument("--seed", type=int, default=7)
    parser.add_argument("--out", default="Experiments/Tetromino/tetromino_tiling.glslinc")
    args = parser.parse_args()
    n = args.size
    if n % 2 or n < 4:
        sys.exit("--size must be even and at least 4")

    shapes = fixed_shapes()
    seed = args.seed
    for attempt in range(50):
        grid = tile(n, shapes, random.Random(seed), max_steps=20 * n * n)
        if grid is not None:
            break
        seed += 1
    else:
        sys.exit("no tiling found in 50 attempts")
    if not check(grid, n, shapes):
        sys.exit("internal error: the tiling does not check")

    counts = [0] * len(shapes)
    for row in grid:
        for s, k in row:
            if k == 0:
                counts[s] += 1
    if 0 in counts:
        sys.exit("a shape is missing from the tiling; try another --seed")

    # One byte per cell: shape in bits 0-4, the cell's index within its shape in bits 5-6.
    # Four cells to a uint, in row order.
    cells = [s | (k << 5) for row in grid for s, k in row]
    words = [cells[i] | cells[i + 1] << 8 | cells[i + 2] << 16 | cells[i + 3] << 24
             for i in range(0, len(cells), 4)]

    lines = [
        "// Generated by Experiments/Tetromino/tools/gen_tiling.py --size %d --seed %d. Do not edit." % (n, seed),
        "// A tiling of a %d x %d torus of cells by tetrominoes, %d pieces." % (n, n, n * n // 4),
        "// Pieces per shape: %s." % ", ".join(str(c) for c in counts),
        "",
        "const int TILING_SIZE = %d;" % n,
        "",
        "// The 19 fixed tetrominoes: each its 4 cells' offsets from its first cell in scan order",
        "// (y down, then x).",
        "const ivec2 TETROMINO_CELLS[76] = ivec2[](",
    ]
    shape_lines = ["\t" + ", ".join("ivec2(%d, %d)" % c for c in shape) for shape in shapes]
    lines.append(",\n".join(shape_lines))
    lines.append(");")
    lines.append("")
    lines.append("// Per cell, row by row, one byte each, four to a uint: the shape (bits 0-4) and the")
    lines.append("// index of this cell within it (bits 5-6).")
    lines.append("const uint TILING[%d] = uint[](" % len(words))
    per_line = 8
    word_lines = ["\t" + ", ".join("0x%08xu" % w for w in words[i:i + per_line])
                  for i in range(0, len(words), per_line)]
    lines.append(",\n".join(word_lines))
    lines.append(");")
    lines.append("")
    Path(args.out).write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print("wrote %s: %dx%d, seed %d, pieces per shape %s" % (args.out, n, n, seed, counts))


if __name__ == "__main__":
    main()
