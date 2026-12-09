"""Inspect and extract image pixels from SQLite PXB slides of the tested layout."""

import argparse
import json
import math
import sqlite3
from contextlib import closing, contextmanager
from io import BytesIO
from pathlib import Path


@contextmanager
def open_slide(path):
    """Open a read-only SQLite snapshot. Paths may contain spaces or punctuation."""
    uri = Path(path).resolve().as_uri() + "?mode=ro"
    with closing(sqlite3.connect(uri, uri=True)) as db:
        db.execute("BEGIN")
        yield db


@contextmanager
def new_output(path):
    """Create a new file exclusively and clean up an interrupted export."""
    stream = path.open("xb")
    try:
        with stream:
            yield stream
    except BaseException:
        path.unlink(missing_ok=True)
        raise


def read_metadata(db):
    """Return slide dimensions, calibration, scanner fields and the stored levels."""
    rows = db.execute(
        "SELECT BigImageWidth, BigImageHeight, Zoom, Magnification, MPP, "
        "ScanTime, InstrumentModel FROM st_baseinfo"
    ).fetchall()
    if len(rows) != 1:
        raise ValueError("Expected one slide metadata record.")
    width, height, zoom, magnification, mpp, scan_time, instrument = rows[0]
    if width <= 0 or height <= 0:
        raise ValueError("Invalid full-resolution dimensions.")

    records = db.execute(
        "SELECT zPos, Scale, COUNT(*), MIN(xPos), MAX(xPos), MIN(yPos), MAX(yPos) "
        "FROM ST_TITLE GROUP BY zPos, Scale ORDER BY zPos, Scale DESC"
    ).fetchall()
    if not records or any(record[1] <= 0 for record in records):
        raise ValueError("Missing tiles or invalid scale.")
    highest_scale = max(record[1] for record in records)
    levels = []
    for z, scale, count, min_x, max_x, min_y, max_y in records:
        if min_x != 0 or min_y != 0:
            raise ValueError("Expected zero-based tile coordinates.")
        downsample = highest_scale / scale
        levels.append({
            "z": z,
            "scale": scale,
            "downsample": downsample,
            "dimensions": [math.ceil(width / downsample), math.ceil(height / downsample)],
            "grid": [max_x + 1, max_y + 1],
            "tiles": count,
        })
    return {
        "full_dimensions": [width, height],
        "zoom_field": zoom,
        "magnification_field": magnification,
        "micrometers_per_pixel": mpp,
        "scan_time": scan_time,
        "instrument_model": instrument,
        "levels": levels,
    }


def origin_tile(db, level):
    row = db.execute(
        "SELECT Title FROM ST_TITLE WHERE xPos=0 AND yPos=0 AND zPos=? AND Scale=?",
        (level["z"], level["scale"]),
    ).fetchone()
    if row is None:
        raise ValueError("Missing tile at the level origin.")
    return row[0]


def read_region(db, level, region):
    """Read (x, y, width, height) in pixels of the selected level into a PIL image."""
    from PIL import Image

    x, y, width, height = region
    level_width, level_height = level["dimensions"]
    if (
        x < 0 or y < 0 or width <= 0 or height <= 0
        or x + width > level_width or y + height > level_height
    ):
        raise ValueError(f"Region is outside {level_width} × {level_height} pixels.")

    z, scale = level["z"], level["scale"]
    with Image.open(BytesIO(origin_tile(db, level)), formats=["JPEG"]) as first_tile:
        tile_width, tile_height = first_tile.size

    min_col, max_col = x // tile_width, (x + width - 1) // tile_width
    min_row, max_row = y // tile_height, (y + height - 1) // tile_height
    result = Image.new("RGB", (width, height))
    seen = set()
    for col in range(min_col, max_col + 1):
        tiles = db.execute(
            "SELECT xPos, yPos, Title FROM ST_TITLE "
            "WHERE xPos=? AND yPos BETWEEN ? AND ? AND zPos=? AND Scale=?",
            (col, min_row, max_row, z, scale),
        )
        for tile_x, tile_y, payload in tiles:
            key = tile_x, tile_y
            if key in seen:
                raise ValueError(f"Duplicate tile at {key}.")
            seen.add(key)
            with Image.open(BytesIO(payload), formats=["JPEG"]) as tile:
                if tile.size != (tile_width, tile_height):
                    raise ValueError(f"Inconsistent JPEG dimensions at tile {key}.")
                result.paste(tile.convert("RGB"), (tile_x * tile_width - x, tile_y * tile_height - y))
    expected = (max_col - min_col + 1) * (max_row - min_row + 1)
    if len(seen) != expected:
        raise ValueError(f"Read {len(seen)} of {expected} tiles needed for this region.")
    return result


def write_pyramid(db, metadata, levels, output):
    """Copy JPEG payloads of one z-plane to a tiled TIFF in row-major order."""
    from PIL import Image, JpegImagePlugin
    from tifffile import TiffWriter

    mpp = metadata["micrometers_per_pixel"]
    # Reserve room for tile offsets, counts and directory tags in classic TIFF.
    budget, = db.execute(
        "SELECT SUM(length(Title) + 32) FROM ST_TITLE WHERE zPos=?", (levels[0]["z"],)
    ).fetchone()
    bigtiff = budget >= 2**32 - 32 * 1024**2
    with new_output(Path(output)) as destination:
        with TiffWriter(destination, bigtiff=bigtiff) as tiff:
            for index, level in enumerate(levels):
                width, height = level["dimensions"]
                z, scale = level["z"], level["scale"]
                first_tile = origin_tile(db, level)
                with Image.open(BytesIO(first_tile), formats=["JPEG"]) as tile:
                    tw, th = tile.size
                    sampling = JpegImagePlugin.get_sampling(tile)
                subsampling = {0: (1, 1), 1: (2, 1), 2: (2, 2)}.get(sampling)
                if subsampling is None:
                    raise ValueError(f"Unsupported JPEG subsampling at scale {scale}.")
                columns, rows = math.ceil(width / tw), math.ceil(height / th)
                positions = db.execute(
                    "SELECT rowid, xPos, yPos FROM ST_TITLE "
                    "WHERE Scale=? AND zPos=? AND xPos<? AND yPos<? ORDER BY yPos, xPos",
                    (scale, z, columns, rows),
                ).fetchall()
                if len(positions) != columns * rows:
                    raise ValueError(f"Incomplete image grid at scale {scale}.")

                def jpeg_tiles():
                    for tile_index, (row_id, x, y) in enumerate(positions):
                        if (y, x) != divmod(tile_index, columns):
                            raise ValueError(f"Missing or duplicate image tile at scale {scale}.")
                        payload, = db.execute(
                            "SELECT Title FROM ST_TITLE WHERE rowid=?", (row_id,)
                        ).fetchone()
                        with Image.open(BytesIO(payload), formats=["JPEG"]) as tile:
                            if (
                                tile.size != (tw, th) or tile.mode != "RGB"
                                or JpegImagePlugin.get_sampling(tile) != sampling
                            ):
                                raise ValueError(f"Incompatible JPEG at scale {scale}, tile {(x, y)}.")
                        yield payload

                pixels_per_cm = 10000 / (mpp * level["downsample"]) if mpp and mpp > 0 else None
                tiff.write(
                    jpeg_tiles(), shape=(height, width, 3), dtype="uint8",
                    photometric="ycbcr", compression="jpeg", tile=(th, tw),
                    subsampling=subsampling, metadata=None, subfiletype=int(index > 0),
                    resolution=(pixels_per_cm, pixels_per_cm) if pixels_per_cm else None,
                    resolutionunit="CENTIMETER" if pixels_per_cm else None,
                )
                print(f"Scale={scale}, {width} × {height} px, {len(positions)} tiles", flush=True)


def main():
    parser = argparse.ArgumentParser(
        description="Read a SQLite PXB slide. Image extraction requires Pillow."
    )
    parser.add_argument("source", type=Path)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("info", help="Print slide metadata and image levels.")
    preview = commands.add_parser("preview", help="Export an overview to PNG or JPEG.")
    preview.add_argument("output", type=Path)
    preview.add_argument("--max-side", type=int, default=2600)
    preview.add_argument("--z", type=int, default=0)
    export = commands.add_parser("export-tiff", help="Copy original JPEG tiles to a pyramidal TIFF.")
    export.add_argument("output", type=Path)
    export.add_argument("--z", type=int, default=0)
    region = commands.add_parser("region", help="Export a region at a selected scale.")
    region.add_argument("output", type=Path)
    for name in ("x", "y", "width", "height"):
        region.add_argument(name, type=int, help="Pixels in the selected image level.")
    region.add_argument("--scale", type=float, help="Default: highest scale at this z.")
    region.add_argument("--z", type=int, default=0)
    args = parser.parse_args()

    try:
        with open_slide(args.source) as db:
            metadata = read_metadata(db)
            if args.command == "info":
                print(json.dumps(metadata, ensure_ascii=False, indent=2))
                return
            levels = [item for item in metadata["levels"] if item["z"] == args.z]
            if not levels:
                raise ValueError(f"No image levels at z={args.z}.")

            if args.output.resolve() == args.source.resolve():
                raise ValueError("Choose an output path different from the source.")
            if args.command == "export-tiff":
                write_pyramid(db, metadata, levels, args.output)
                return

            if args.command == "preview":
                if args.max_side <= 0:
                    raise ValueError("Maximum side must be positive.")
                level = next(
                    (item for item in levels if max(item["dimensions"]) <= args.max_side),
                    levels[-1],
                )
                image = read_region(db, level, (0, 0, *level["dimensions"]))
                image.thumbnail((args.max_side, args.max_side))
            else:
                level = levels[0] if args.scale is None else next(
                    (item for item in levels if item["scale"] == args.scale), None
                )
                if level is None:
                    raise ValueError(f"No image level at scale={args.scale}, z={args.z}.")
                image = read_region(db, level, (args.x, args.y, args.width, args.height))

            suffix = args.output.suffix.lower()
            if suffix not in (".png", ".jpg", ".jpeg"):
                raise ValueError("Choose a .png or .jpg output file.")
            with new_output(args.output) as output:
                if suffix == ".png":
                    image.save(output, format="PNG")
                else:
                    image.save(output, format="JPEG", quality=95, subsampling=0)
            print(f"{image.width} × {image.height} px, Scale={level['scale']}, z={level['z']}")
    except (ImportError, OSError, ValueError, sqlite3.Error) as error:
        parser.exit(1, f"PXB: {error}\n")


if __name__ == "__main__":
    main()
