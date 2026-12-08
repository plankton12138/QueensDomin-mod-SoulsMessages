"""Generate crisp full-color retro pixel-art PNG assets for QDSoulsMessages."""

import os
import struct
import zlib

ASSETS_DIR = r"c:\Projects\mods\mod\QDSoulsMessages\Assets"


def write_png_rgba(path: str, width: int, height: int, pixels: list[list[tuple[int, int, int, int]]]) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        for x in range(width):
            r, g, b, a = pixels[y][x]
            raw.extend((r & 0xFF, g & 0xFF, b & 0xFF, a & 0xFF))

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)


def make_canvas(w: int, h: int) -> list[list[tuple[int, int, int, int]]]:
    return [[(0, 0, 0, 0) for _ in range(w)] for _ in range(h)]


def put(canvas, x: int, y: int, rgba: tuple[int, int, int, int]) -> None:
    h = len(canvas)
    w = len(canvas[0])
    if 0 <= x < w and 0 <= y < h:
        _, _, _, a0 = canvas[y][x]
        _, _, _, a1 = rgba
        if a1 >= a0:
            canvas[y][x] = rgba


def put_bold(canvas, x: int, y: int, rgba: tuple[int, int, int, int], w: int = 2, h: int = 2) -> None:
    for dy in range(h):
        for dx in range(w):
            put(canvas, x + dx, y + dy, rgba)


THEMES = {
    "normal": {
        "core": (255, 214, 136, 210),   # warm weathered amber
        "mid": (224, 146, 56, 150),     # burnt ochre
        "halo": (155, 72, 22, 70),      # soft ember halo
        "mist": (224, 146, 56, 32),
        "featured": False,
    },
    "featured": {
        "core": (255, 246, 212, 225),   # luminous pale antique-gold
        "mid": (242, 184, 68, 168),     # rich gold glow
        "halo": (205, 108, 28, 82),     # warm aureole
        "mist": (242, 184, 68, 42),
        "featured": True,
    },
    "own": {
        "core": (205, 248, 255, 215),   # cool spirit-cyan
        "mid": (88, 215, 245, 155),     # pale teal glow
        "halo": (28, 122, 165, 75),     # soft cyan halo
        "mist": (88, 215, 245, 36),
        "featured": False,
    },
}


def put_blend(canvas, x: int, y: int, rgba: tuple[int, int, int, int]) -> None:
    h = len(canvas)
    w = len(canvas[0])
    if 0 <= x < w and 0 <= y < h:
        r0, g0, b0, a0 = canvas[y][x]
        r1, g1, b1, a1 = rgba
        if a1 <= 0:
            return
        if a0 == 0 or a1 >= a0:
            canvas[y][x] = rgba
        else:
            # Subtle additive/lerp tint when weaker halo sits next to existing pixel
            t = a1 / 255.0
            canvas[y][x] = (
                int(r0 * (1 - t * 0.25) + r1 * (t * 0.25)),
                int(g0 * (1 - t * 0.25) + g1 * (t * 0.25)),
                int(b0 * (1 - t * 0.25) + b1 * (t * 0.25)),
                a0,
            )


def _draw_sigil_glyph_2x(canvas, gx: int, gy: int, pattern: list[str],
                         core: tuple[int, int, int, int],
                         mid: tuple[int, int, int, int],
                         halo: tuple[int, int, int, int]) -> None:
    for dy, row in enumerate(pattern):
        for dx, ch in enumerate(row):
            if ch == "#":
                px, py = gx + dx * 2, gy + dy * 2
                for oy in range(-2, 4):
                    for ox in range(-2, 4):
                        put_blend(canvas, px + ox, py + oy, halo)
    for dy, row in enumerate(pattern):
        for dx, ch in enumerate(row):
            if ch == "#":
                px, py = gx + dx * 2, gy + dy * 2
                for oy in range(-1, 3):
                    for ox in range(-1, 3):
                        put_blend(canvas, px + ox, py + oy, mid)
    for dy, row in enumerate(pattern):
        for dx, ch in enumerate(row):
            if ch == "#":
                put_bold(canvas, gx + dx * 2, gy + dy * 2, core, 2, 2)


# 4 original compact ancient geometric glyphs (distinct from Jigeki/Puwema/Sipeha/Wodaso)
SIGIL_GLYPHS = [
    # Upper ward spire: split pillar with diagonal notch
    [
        "  #  ",
        " # # ",
        "  #  ",
        " ### ",
        "  #  ",
        " # # ",
    ],
    # Left ward: angled hooked rune
    [
        " ### ",
        "#   #",
        "  ## ",
        " #   ",
        "#####",
    ],
    # Right ward: twin chevron ward
    [
        " ### ",
        "#   #",
        " ##  ",
        "   # ",
        "#####",
    ],
    # Lower anchor: broken seal cradle
    [
        "# # #",
        " ### ",
        "  #  ",
        " # # ",
        "  #  ",
    ],
]


def build_rune(kind: str) -> list[list[tuple[int, int, int, int]]]:
    """Build a 128x128 organic weathered octagonal/lozenge relic sigil (no box, no arrow)."""
    w, h = 128, 128
    c = make_canvas(w, h)
    th = THEMES[kind]
    core, mid, halo, mist = th["core"], th["mid"], th["halo"], th["mist"]
    featured = th["featured"]

    cx, cy = 63.5, 63.5

    # 1. Soft dithered radial dust aura fading smoothly to alpha=0 well inside margins
    for y in range(18, 110):
        for x in range(18, 110):
            dx = abs(x - cx)
            dy = abs(y - cy)
            # Chamfered octagonal distance metric (non-rectangular, non-triangular)
            oct_r = max(dx, dy) * 0.62 + (dx + dy) * 0.36
            if 12.0 <= oct_r <= 45.0:
                noise = _hash2d(x, y, 707 if not featured else 808)
                falloff = max(0.0, 1.0 - abs(oct_r - 30.0) / 16.0)
                if ((x + y) % 2 == 0) and noise < (0.42 * falloff + 0.08):
                    a = int(mist[3] * (0.45 + 0.55 * falloff))
                    if a > 4:
                        put_blend(c, x, y, (mist[0], mist[1], mist[2], a))

    # 2. Weathered carved octagonal/lozenge sigil ring (broken stone-carved arcs, no rectangular box)
    for y in range(20, 108):
        for x in range(20, 108):
            dx = abs(x - cx)
            dy = abs(y - cy)
            oct_r = max(dx, dy) * 0.62 + (dx + dy) * 0.36
            # Carve intentional ancient weathering gaps along diagonals & cardinal notches
            ang_gap = (abs(dx - dy) < 2.2) or (dx < 2.0 and dy > 32.0) or (dy < 2.0 and dx > 32.0)
            chip = _hash2d(x // 2, y // 2, 919) < 0.14
            if not ang_gap and not chip:
                if 34.5 <= oct_r <= 37.8:
                    put_blend(c, x, y, mid)
                elif 33.2 <= oct_r <= 39.2:
                    put_blend(c, x, y, halo)

            # Inner subtle segmented concentric lozenge hairline (featured gets brighter double arc)
            inner_r = (dx + dy) * 0.66
            if not ang_gap and (24.0 <= inner_r <= 25.4):
                if featured or ((x + y) % 3 != 0):
                    put_blend(c, x, y, mid if featured else halo)

    # 3. Four symmetric carved stone facet pips (left, right, top-left/right shoulders — NO top-center arrow!)
    pips = [
        (24, 62), (100, 62),  # left / right cardinal ward pips
        (42, 30), (82, 30),   # upper shoulder notches
        (42, 94), (82, 94),   # lower shoulder notches
    ]
    for px, py in pips:
        put_bold(c, px - 1, py - 1, halo, 6, 6)
        put_bold(c, px, py, mid, 4, 4)
        if featured:
            put_bold(c, px + 1, py + 1, core, 2, 2)

    # 4. Central triad/cluster of 4 original ancient geometric glyphs
    _draw_sigil_glyph_2x(c, 59, 36, SIGIL_GLYPHS[0], core, mid, halo)
    _draw_sigil_glyph_2x(c, 42, 57, SIGIL_GLYPHS[1], core, mid, halo)
    _draw_sigil_glyph_2x(c, 74, 57, SIGIL_GLYPHS[2], core, mid, halo)
    _draw_sigil_glyph_2x(c, 59, 77, SIGIL_GLYPHS[3], core, mid, halo)

    # Central glowing nexus diamond (4x4 soft core)
    put_bold(c, 61, 61, halo, 6, 6)
    put_bold(c, 62, 62, core if featured else mid, 4, 4)

    return c


def build_badge(featured: bool) -> list[list[tuple[int, int, int, int]]]:
    w, h = 24, 24
    c = make_canvas(w, h)
    if featured:
        bg = (42, 30, 14, 230)
        border = (242, 184, 75, 255)
        accent = (255, 241, 194, 255)
        dark = (120, 74, 24, 255)
    else:
        bg = (28, 25, 22, 220)
        border = (186, 134, 68, 255)
        accent = (232, 150, 58, 255)
        dark = (90, 66, 38, 255)

    for y in range(2, 22):
        for x in range(2, 22):
            put(c, x, y, bg)

    for i in range(2, 22):
        put(c, i, 2, border)
        put(c, i, 21, border)
        put(c, 2, i, border)
        put(c, 21, i, border)
    for i in range(3, 21):
        put(c, i, 3, dark)
        put(c, i, 20, dark)
    for cx, cy in ((2, 2), (21, 2), (2, 21), (21, 21)):
        put(c, cx, cy, accent)

    if featured:
        crown = [
            "            ",
            " #   ##   # ",
            " #  #  #  # ",
            " ## #### ## ",
            " ########## ",
            " #########  ",
            "   ######   ",
            "  ########  ",
            "    ####    ",
            "     ##     ",
        ]
        for dy, row in enumerate(crown):
            for dx, ch in enumerate(row):
                if ch == "#":
                    put(c, 6 + dx, 7 + dy, accent)
    else:
        stone = [
            "     ##     ",
            "    ####    ",
            "   ##  ##   ",
            "  ## ## ##  ",
            " ##  ##  ## ",
            " ## #### ## ",
            "  ## ## ##  ",
            "   ##  ##   ",
            "    ####    ",
            "     ##     ",
        ]
        for dy, row in enumerate(stone):
            for dx, ch in enumerate(row):
                if ch == "#":
                    put(c, 6 + dx, 7 + dy, accent)

    return c


def _hash2d(ix: int, iy: int, seed: int) -> float:
    """Deterministic 2D integer hash returning [0.0, 1.0)."""
    n = (ix * 374761393 + iy * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    n = (n ^ (n >> 16)) & 0xFFFFFFFF
    return n / 4294967296.0


def _periodic_value_noise(x: int, y: int, period: int, cell_size: int, seed: int) -> float:
    """Tileable 2D value noise over a (period * cell_size) wrap-around grid."""
    gx = x / cell_size
    gy = y / cell_size
    x0 = int(gx) % period
    y0 = int(gy) % period
    x1 = (x0 + 1) % period
    y1 = (y0 + 1) % period
    tx = gx - int(gx)
    ty = gy - int(gy)
    # Smoothstep for organic mottled stone patches while keeping retro pixel crispness
    sx = tx * tx * (3.0 - 2.0 * tx)
    sy = ty * ty * (3.0 - 2.0 * ty)
    v00 = _hash2d(x0, y0, seed)
    v10 = _hash2d(x1, y0, seed)
    v01 = _hash2d(x0, y1, seed)
    v11 = _hash2d(x1, y1, seed)
    nx0 = v00 + (v10 - v00) * sx
    nx1 = v01 + (v11 - v01) * sx
    return nx0 + (nx1 - nx0) * sy


def build_stone_bg() -> list[list[tuple[int, int, int, int]]]:
    """Build a 64x64 seamless mottled dark indigo-slate pixel stone noise texture."""
    size = 64
    c = make_canvas(size, size)

    # Retro PS1/King's Field dark indigo-slate stone palette (8 quantized tones)
    palette = [
        (22, 25, 48, 255),   # deep crevice
        (28, 32, 60, 255),   # dark indigo shadow
        (34, 39, 72, 255),   # base dark slate
        (40, 46, 84, 255),   # mid indigo stone
        (47, 54, 96, 255),   # mottled slate
        (55, 63, 109, 255),  # worn stone grain
        (63, 72, 122, 255),  # subtle mineral fleck
        (72, 82, 136, 255),  # crisp slate highlight
    ]

    bayer4 = (
        (0, 8, 2, 10),
        (12, 4, 14, 6),
        (3, 11, 1, 9),
        (15, 7, 13, 5),
    )

    for y in range(size):
        for x in range(size):
            # Multi-octave periodic noise with periods dividing 64 for exact seam-free tiling
            n_coarse = _periodic_value_noise(x, y, 4, 16, 101)     # 16px mottled patches
            n_mid = _periodic_value_noise(x, y, 8, 8, 202)         # 8px stone lumps
            n_fine = _periodic_value_noise(x, y, 16, 4, 303)       # 4px rough grain
            # Crisp 2x2 pixel-art cluster noise + 1x1 grit
            px2 = _hash2d((x // 2) % 32, (y // 2) % 32, 404)
            px1 = _hash2d(x % 64, y % 64, 505)

            # Subtle horizontal stratified stone streaks (periodic)
            streak = _periodic_value_noise((x // 2) % 32, y, 16, 2, 606)

            val = (
                n_coarse * 0.34
                + n_mid * 0.28
                + n_fine * 0.16
                + px2 * 0.10
                + px1 * 0.06
                + streak * 0.06
            )

            # Ordered 4x4 Bayer dither before quantizing to retro 8-tone indigo-slate palette
            dither = (bayer4[y & 3][x & 3] / 16.0 - 0.5) * 0.11
            scaled = max(0.0, min(0.999, val + dither))
            idx = int(scaled * len(palette))
            c[y][x] = palette[idx]

    return c


def build_chisel_border(gold: bool) -> list[list[tuple[int, int, int, int]]]:
    """Build a 64x64 9-slice hollow chisel frame (8px border, alpha=0 in [8..55, 8..55]).

    Middle 48px spans ([8..55]) wrap seamlessly modulo 48 so 1:1 tiling has zero seams.
    """
    size = 64
    border = 8
    c = make_canvas(size, size)

    if gold:
        rim_outer = (14, 12, 7, 255)      # #0E0C07
        rim_inner = (22, 18, 9, 255)      # #161209
        bevel_dark = (87, 75, 31, 255)    # #574B1F
        shade_mid = (118, 100, 38, 255)   # #766426
        core_tones = [
            (138, 114, 44, 255),
            (158, 134, 52, 255),
            (178, 152, 60, 255),
            (196, 168, 68, 255),
        ]
        hi_tones = [
            (184, 162, 74, 255),
            (206, 184, 88, 255),
            (226, 204, 106, 255),
        ]
        seed = 1101
    else:
        rim_outer = (11, 13, 18, 255)     # #0B0D12
        rim_inner = (18, 21, 29, 255)     # #12151D
        bevel_dark = (46, 51, 62, 255)    # #2E333E
        shade_mid = (72, 79, 94, 255)     # #484F5E
        core_tones = [
            (88, 96, 113, 255),
            (102, 111, 130, 255),
            (116, 126, 147, 255),
            (130, 141, 163, 255),
        ]
        hi_tones = [
            (134, 145, 168, 255),
            (152, 164, 188, 255),
            (170, 182, 206, 255),
        ]
        seed = 2202

    for y in range(size):
        for x in range(size):
            if border <= x < size - border and border <= y < size - border:
                continue  # Keep [8..55, 8..55] strictly alpha=0

            d_top = y
            d_bot = (size - 1) - y
            d_left = x
            d_right = (size - 1) - x
            d = min(d_top, d_bot, d_left, d_right)

            # Determine whether this pixel sits on the lit (top/left) or shaded (bottom/right) bevel
            is_lit = min(d_top, d_left) <= min(d_bot, d_right)

            # Periodic coordinate along the 48px middle span so edges tile seamlessly
            if border <= x < size - border:
                gx = (x - border) % 48
                gy = d
                # Periodic 48-px stone grain along X
                grain_a = _periodic_value_noise(gx, y, 12, 4, seed)
                grain_b = _hash2d(gx % 48, d, seed + 17)
            elif border <= y < size - border:
                gy = (y - border) % 48
                gx = d
                # Periodic 48-px stone grain along Y
                grain_a = _periodic_value_noise(x, gy, 12, 4, seed + 31)
                grain_b = _hash2d(d, gy % 48, seed + 43)
            else:
                # 8x8 corners
                grain_a = _hash2d(x // 2, y // 2, seed + 61)
                grain_b = _hash2d(x, y, seed + 79)

            grain = grain_a * 0.65 + grain_b * 0.35

            if d == 0:
                c[y][x] = rim_outer
            elif d == 7:
                c[y][x] = rim_inner
            elif d == 1:
                c[y][x] = bevel_dark if not is_lit else (shade_mid if grain > 0.45 else bevel_dark)
            elif d == 6:
                c[y][x] = shade_mid if not is_lit else bevel_dark
            elif d == 2:
                if is_lit:
                    idx = min(len(hi_tones) - 1, int(grain * len(hi_tones)))
                    c[y][x] = hi_tones[idx]
                else:
                    c[y][x] = shade_mid if grain < 0.6 else core_tones[0]
            elif d == 5:
                if is_lit:
                    c[y][x] = core_tones[0] if grain > 0.45 else shade_mid
                else:
                    c[y][x] = bevel_dark if grain < 0.4 else shade_mid
            else:
                # d in {3, 4}: main weathered chisel stone/gold band
                if is_lit:
                    idx = min(len(core_tones) - 1, max(1, int(grain * len(core_tones))))
                    c[y][x] = core_tones[idx]
                else:
                    idx = min(len(core_tones) - 2, int(grain * (len(core_tones) - 1)))
                    c[y][x] = core_tones[idx]

            # Subtle carved mitered notch on corners at d in {3, 4} for authentic PS1 chisel look
            in_corner = (x < border or x >= size - border) and (y < border or y >= size - border)
            if in_corner and d in (3, 4) and ((x in (3, 4, 59, 60)) and (y in (3, 4, 59, 60))):
                c[y][x] = hi_tones[-1] if is_lit else shade_mid

    return c


def main() -> None:
    write_png_rgba(os.path.join(ASSETS_DIR, "rune_normal.png"), 128, 128, build_rune("normal"))
    write_png_rgba(os.path.join(ASSETS_DIR, "rune_featured.png"), 128, 128, build_rune("featured"))
    write_png_rgba(os.path.join(ASSETS_DIR, "rune_own.png"), 128, 128, build_rune("own"))
    write_png_rgba(os.path.join(ASSETS_DIR, "badge_normal.png"), 24, 24, build_badge(False))
    write_png_rgba(os.path.join(ASSETS_DIR, "badge_featured.png"), 24, 24, build_badge(True))
    write_png_rgba(os.path.join(ASSETS_DIR, "ui_stone_bg.png"), 64, 64, build_stone_bg())
    write_png_rgba(os.path.join(ASSETS_DIR, "ui_gold_border.png"), 64, 64, build_chisel_border(True))
    write_png_rgba(os.path.join(ASSETS_DIR, "ui_stone_border.png"), 64, 64, build_chisel_border(False))
    print("Generated 8 pixel-art PNGs in", ASSETS_DIR)


if __name__ == "__main__":
    main()
