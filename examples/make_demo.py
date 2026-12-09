"""Create a small SQLite PXB example with synthetic color tiles."""
import argparse
import math
import sqlite3
from contextlib import closing
from io import BytesIO
from pathlib import Path

from PIL import Image


def create_demo(path):
    width, height, side = 97, 65, 32
    path.touch(exist_ok=False)
    try:
        with closing(sqlite3.connect(path)) as db, db:
            db.executescript("""
                CREATE TABLE st_baseinfo (
                    BigImageWidth INTEGER, BigImageHeight INTEGER, Zoom INTEGER,
                    Magnification REAL, MPP REAL, ScanTime TEXT, InstrumentModel TEXT
                );
                CREATE TABLE ST_TITLE (
                    xPos INTEGER, yPos INTEGER, zPos INTEGER, Scale REAL, Title BLOB
                );
                CREATE INDEX coords ON ST_TITLE (xPos, yPos, zPos, Scale);
            """)
            db.execute("INSERT INTO st_baseinfo VALUES (97, 65, 20, 20, 0.25, '', 'Synthetic')")
            for z in (0, 1):
                for scale in (20, 10):
                    step = 20 // scale
                    columns = math.ceil(width / (step * side))
                    rows = math.ceil(height / (step * side))
                    for y in range(rows + int(scale == 10)):  # exercise scanner padding
                        for x in range(columns):
                            tile = Image.new("RGB", (side, side))
                            tile.putdata([
                                ((x * side + u) * step % 256, (y * side + v) * step % 256, 40 + z * 120)
                                for v in range(side) for u in range(side)
                            ])
                            encoded = BytesIO()
                            tile.save(encoded, format="JPEG", quality=95)
                            db.execute("INSERT INTO ST_TITLE VALUES (?, ?, ?, ?, ?)",
                                       (x, y, z, scale, encoded.getvalue()))
    except BaseException:
        path.unlink(missing_ok=True)
        raise


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    create_demo(parser.parse_args().output)
