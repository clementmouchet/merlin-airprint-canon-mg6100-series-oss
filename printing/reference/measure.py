#!/usr/bin/env python3
"""Reproduce and compare the MG6100 ink measurements offline.

  python3 measure.py chart chart.ppm
  python3 measure.py extract reference.esc glossy.csv
  python3 measure.py raster driver.ppd chart.raster
  python3 measure.py compare reference.esc driver.esc
  python3 measure.py chart --ramp --dpi 300 fast.ppm
  python3 measure.py extract --ramp fast.esc fast.csv
  python3 measure.py raster driver.ppd --preset FastBlackWhite fast.raster
  python3 measure.py raster driver.ppd --preset HighColor --duplex duplex.raster

Render the PPM without scaling using the reference filter. Send the CUPS raster
to rastertomg6100 with the same APPrinterPreset and media=w288h432 (omit
media for CDHigh). Pass Duplex=DuplexNoTumble for --duplex, Duplex=None for
--simplex and Resolution=300dpi for --dpi 300. Redirect filter output to the
.esc file. Use - for stdout.

The CSV lists 8,000 RGB samples or 256 grey samples, in ESC (L ink order.
Use --ramp when extracting or comparing grey bands with more than one ink.
"""

import argparse
import ctypes
import itertools
import os
from pathlib import Path
import random
import struct
import sys

SLOTS = {"K": 0, "C": 1, "M": 3, "Y": 5, "k": 7, "H": 9}
COLS, SIZE, SAMPLE = 80, 28, 22
KNOTS = [0, 1, 4, 9, *range(16, 241, 16), 255]
NODES, HOLDOUT = len(KNOTS)**3, 416
# Fit the validation patches in two rectangles clear of a 43 mm CD hub.
CD_X = [670 + i * SIZE for i in range(50)]
CD_Y = [top + i * SIZE for top in (400, 2000) for i in range(12)]
# Relative dot weights in hundredths from Gutenprint's canon-inks.h.
WEIGHTS = {2: (0, 100), 3: (0, 50, 100), 4: (0, 45, 68, 100),
           5: (0, 45, 55, 68, 100), 6: (0, 20, 40, 60, 80, 100),
           8: (0, 14, 29, 43, 58, 71, 86, 100)}


def chart():
    rng = random.Random(6100)
    # Blue varies fastest. Keep the following validation patches out of the table.
    colors = list(itertools.product(KNOTS, repeat=3))
    colors.extend((v,) * 3 for v in range(8, 256, 16))
    colors.extend(tuple(rng.randrange(256) for _ in range(3)) for _ in range(400))
    colors.extend((v,) * 3 for v in range(256))
    colors.extend(tuple(rng.randrange(32) for _ in range(3)) for _ in range(512))
    colors.extend([(255,) * 3] * (-len(colors) % COLS))
    return colors


def raster_header(ppd, preset, duplex, dpi):
    # Mark the staged PPD directly, preserving samples without ColorSync.
    cups = ctypes.CDLL("/usr/lib/libcups.2.dylib" if sys.platform == "darwin" else "libcups.so.2")
    cups.ppdOpenFile.restype = ctypes.c_void_p
    cups.ppdFindAttr.restype = ctypes.c_void_p
    handle = ctypes.c_void_p(cups.ppdOpenFile(os.fsencode(ppd)))
    if not handle:
        raise ValueError(f"Cannot open {ppd}")
    if not cups.ppdFindAttr(handle, b"APPrinterPreset", preset.encode()):
        cups.ppdClose(handle)
        raise ValueError(f"Unknown preset {preset}")
    options = ctypes.c_void_p()
    media = "" if preset in ("CDHigh", "CDHighHub") else "media=w288h432 "
    sides = {None: "", True: " Duplex=DuplexNoTumble", False: " Duplex=None"}[duplex]
    resolution = " Resolution=300dpi" if dpi == 300 else ""
    job = f"{media}APPrinterPreset={preset}{sides}{resolution}".encode()
    count = cups.cupsParseOptions(job, 0, ctypes.byref(options))
    page = ctypes.create_string_buffer(1796)  # cups_page_header2_t
    cups.ppdMarkDefaults(handle)
    cups.cupsMarkOptions(handle, count, options)
    status = cups.cupsRasterInterpretPPD(page, handle, count, options, None)
    cups.ppdClose(handle)
    cups.cupsFreeOptions(count, options)
    width, height, _, bits, depth, stride, order, space = struct.unpack_from("=8I", page, 372)
    sizes = ((2742, 2742),) if preset in ("CDHigh", "CDHighHub") else ((2400, 3600), (1200, 1800))
    if (status or (width, height) not in sizes or
            (bits, order) != (8, 0) or (space, depth, stride) not in
            ((1, 24, width * 3), (0, 8, width))):
        raise ValueError(f"Unexpected raster size or pixel format for {preset}")
    # Uncompressed CUPS Raster v3
    return struct.pack("=I", 0x52615333) + page.raw, width, height, space


def disc_chart(header, width, height):
    result = bytearray(header) + bytearray(b"\xff") * (3 * width * height)
    for (y, x), rgb in zip(itertools.product(CD_Y, CD_X), chart()[NODES:]):
        for line in range(y, y + SIZE):
            start = len(header) + (line * width + x) * 3
            result[start:start + SIZE * 3] = bytes(rgb) * SIZE
    return result


def make_chart(ppd=None, preset=None, ramp=False, dpi=600, duplex=None):
    space = 1  # RGB
    if ppd:
        header, width, height, space = raster_header(ppd, preset, duplex, dpi)
        ramp = ramp or space == 0
        if preset in ("CDHigh", "CDHighHub"):
            if ramp:
                raise ValueError("CDHigh requires the RGB chart")
            return disc_chart(header, width, height)
    if ramp:
        colors = [(i,) * (1 if space == 0 else 3) for i in range(256)]
        cols = 1
    else:
        colors, cols = chart(), COLS
    rows = len(colors) // cols
    if not ppd:
        if ramp:
            width, height = 512 * dpi // 600, 3072 * dpi // 600
        else:
            # A4 fits the same full reference chart even at 300 dpi.
            width, height = cols * SIZE, rows * SIZE
        header = f"P6\n{width} {height}\n255\n".encode()
    result = bytearray(header)
    for i in range(rows):
        band = colors[i * cols:(i + 1) * cols]
        row = b"".join(bytes(rgb) * (width // cols) for rgb in band)
        result.extend(row * ((i + 1) * height // rows - i * height // rows))
    return result


def dot_tables(bits, levels):
    # Standard plain-paper C and M encode five base-3 digits per byte.
    # All the other MG6100 planes use fixed-width fields, most significant first.
    if (bits, levels) == (0x22, 3):
        base, pixels = 3, 5
    elif (bits, levels) in ((1, 2), (2, 4), (4, 5), (4, 6), (4, 8)):
        base, pixels = 2**bits, 8 // bits
    else:
        raise ValueError(f"Unsupported dot encoding {bits:#x}, {levels} levels")
    lookup = WEIGHTS[levels] + (255,) * (base - levels)
    return [bytes(lookup[b // base**pos % base] if b < base**pixels else 255
                  for b in range(256)) for pos in reversed(range(pixels))]


def unpack(block, width, lines, tables):
    # Canon can omit the entire plane for a blank band. Otherwise each
    # PackBits row ends in 0x80. Dot codes run from the high bits to the low.
    if not block:
        return [bytes(width)] * lines
    rows = []
    packed = bytearray()
    i = 0
    while i < len(block):
        code = block[i]
        i += 1
        if code == 128:
            end = len(packed) * len(tables)
            row = bytearray(max(width, end))
            for j, table in enumerate(tables):
                values = packed.translate(table)
                if 255 in values:
                    raise ValueError("Invalid dot code")
                row[j:end:len(tables)] = values
            rows.append(row)
            packed.clear()
        elif code < 128:
            packed.extend(block[i:i + code + 1])
            i += code + 1
        else:
            packed.extend(block[i:i + 1] * (257 - code))
            i += 1
    if i != len(block) or packed or len(rows) != lines:
        raise ValueError(f"Malformed {lines}-line raster block")
    return rows


def measure(path, reference, ramp=False):
    data = path.read_bytes()
    offset = data.index(b"\x1b(d")
    headers, blocks = {}, []
    while data[offset:offset + 2] == b"\x1b(":
        cmd, length = struct.unpack_from("<cH", data, offset + 2)
        offset += 5
        payload = data[offset:offset + length]
        if len(payload) != length:
            raise ValueError(f"Truncated command in {path}")
        offset += length
        if cmd == b"F":
            blocks.append(payload)
        elif blocks:
            break
        else:
            headers[cmd] = payload

    inks = headers[b"L"].decode("ascii")
    lines, = headers[b"J"]
    dpi, ydpi = struct.unpack(">HH", headers[b"d"])
    if (inks not in ("CMYkH", "CMYk", "CMYK", "K") or dpi != ydpi or
            (dpi, lines) not in ((600, 16), (300, 8))):
        raise ValueError(f"Unsupported MG6100 raster in {path}")
    ramp = ramp or inks == "K"
    rows, cols = (256, 1) if ramp else (len(chart()) // COLS, COLS)
    # The native PPM starts at the raster origin. Gutenprint scales the
    # CUPS page to the imageable area recorded in ESC (p in printer dots.
    width, height = struct.unpack_from(">II", headers[b"p"], 22)
    width, height = width * dpi // 600, height * dpi // 600
    if ramp:
        sample_w, sample_h = 512 * dpi // 600, (12 if reference else 8) * dpi // 600
        if reference:
            width, height = sample_w, rows * sample_h
    else:
        sample_w = sample_h = SAMPLE if reference or dpi == 600 else 10
        if reference:
            width, height = cols * SIZE, rows * SIZE
    if not reference and headers[b"l"][0] == 0x3a:  # Tray G
        # The 329 pt label starts 11 pt from the tray's left edge.
        # The printer's vertical offset is a separate paper advance.
        height = 329 * dpi // 72
        margin = (SIZE - SAMPLE) // 2
        xs = [x + 11 * dpi // 72 + margin for x in CD_X]
        ys = [y + margin for y in CD_Y]
    else:
        xs = [round((i + .5) * width / cols - sample_w / 2) for i in range(cols)]
        ys = [round((i + .5) * height / rows - sample_h / 2) for i in range(rows)]
    expected = ((height + lines - 1) // lines) * len(inks)
    # The native filter can omit the final blank band of a monochrome ramp.
    if (reference and ramp and len(blocks) == expected - len(inks) and
            cmd == b"e" and payload == b"\x00\x01"):
        blocks.extend([b""] * len(inks))
    if (xs[0] < 0 or xs[-1] + sample_w > width or ys[0] < 0 or
            ys[-1] + sample_h > height or len(blocks) != expected):
        raise ValueError(f"Unexpected chart dimensions or truncated data in {path}")
    channels = []
    for index, ink in enumerate(inks):
        tables = dot_tables(*struct.unpack_from(">BH", headers[b"t"], 3 + 3 * SLOTS[ink]))
        plane = []
        for block in blocks[index::len(inks)]:
            plane.extend(unpack(block, width, lines, tables))
        channels.append([sum(sum(line[x:x + sample_w]) for line in plane[y:y + sample_h])
                         for y in ys for x in xs])
    return inks, list(zip(*channels)), sample_w * sample_h


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("chart", "raster", "extract", "compare"):
        command = commands.add_parser(name)
        command.add_argument("--ramp", action="store_true", help="use 256 grey bands (automatic for K)")
        if name in ("chart", "raster"):
            command.add_argument("--dpi", type=int, choices=(300, 600), default=600)
        if name == "raster":
            command.add_argument("ppd", type=Path)
            command.add_argument("--preset", default="GlossyIJ")
            sides = command.add_mutually_exclusive_group()
            sides.add_argument("--duplex", action="store_true", help="set Duplex=DuplexNoTumble")
            sides.add_argument("--simplex", dest="duplex", action="store_false", help="set Duplex=None")
            command.set_defaults(duplex=None)
        if name in ("extract", "compare"):
            command.add_argument("reference", type=Path)
        if name == "compare":
            command.add_argument("driver", type=Path)
        else:
            command.add_argument("output", nargs="?", default="-")
    args = parser.parse_args()
    if args.command == "compare":
        inks, reference, area = measure(args.reference, True, args.ramp)
        output_inks, driver, output_area = measure(args.driver, False, args.ramp)
        # The disc raster fits just the validation patches.
        if len(reference) > NODES:
            reference = reference[NODES:]
        if len(driver) > NODES:
            driver = driver[NODES:]
        if inks != output_inks or len(reference) != len(driver):
            raise ValueError("Chart and inks must agree for both streams")
        errors = [[abs(a / area - b / output_area) for a, b in zip(r, d)]
                  for r, d in zip(reference, driver)]
        if len(errors) == 256:
            report(inks, errors, "grey ramp")
        else:
            report(inks, errors[:HOLDOUT], "validation")
            report(inks, errors[HOLDOUT:HOLDOUT + 256], "grey ramp")
            report(inks, errors[HOLDOUT + 256:HOLDOUT + 768], "shadow")
        return
    if args.command == "extract":
        inks, samples, area = measure(args.reference, True, args.ramp)
        result = "".join(",".join(str(round(v * 65535 / (100 * area))) for v in row) + "\n"
                         for row in samples[:NODES]).encode()
    elif args.command == "raster":
        result = make_chart(args.ppd, args.preset, args.ramp, args.dpi, args.duplex)
    else:
        result = make_chart(ramp=args.ramp, dpi=args.dpi)
    if args.output == "-":
        sys.stdout.buffer.write(result)
    else:
        Path(args.output).write_bytes(result)


def report(inks, errors, label):
    print(f"Absolute differences in nominal coverage over {len(errors)} {label} patches (percentage points)")
    print("Ink       Mean      Max")
    all_errors = list(itertools.chain.from_iterable(errors))
    for ink, values in zip([*inks, "All"], [*zip(*errors), all_errors]):
        print(f"{ink:4s} {sum(values) / len(values):9.4f} {max(values):8.4f}")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, OSError, ValueError, struct.error) as exc:
        sys.exit(f"Cannot process chart ({exc})")
