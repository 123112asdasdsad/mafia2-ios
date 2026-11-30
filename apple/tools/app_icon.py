#!/usr/bin/env python3
"""The iOS app icon from the user's own game: the largest icon in pc/mafia2.exe's resources, centred on black like the
Android build's launcher icon (tools/icon_from_game.py). Generated at build time; no game asset is kept in the repo.
Usage: app_icon.py <mafia2.exe> <out.png (1024x1024)>"""
import io
import struct
import sys

import pefile
from PIL import Image


def largest_icon(exe):
    pe = pefile.PE(exe)
    icons, group = {}, None
    for t in pe.DIRECTORY_ENTRY_RESOURCE.entries:
        for e in t.directory.entries:
            lang = e.directory.entries[0]
            data = pe.get_data(lang.data.struct.OffsetToData, lang.data.struct.Size)
            if t.id == 3:
                icons[e.id] = data
            elif t.id == 14 and group is None:
                group = data
    # GRPICONDIR: reserved, type, count; entries of 14 bytes ending with the RT_ICON id
    _, _, count = struct.unpack_from("<HHH", group, 0)
    best = None
    for i in range(count):
        w, h, colors, _, planes, bpp, size, rid = struct.unpack_from("<BBBBHHIH", group, 6 + 14 * i)
        dim = (w or 256) * (h or 256)
        if best is None or (dim, bpp) > best[0]:
            best = ((dim, bpp), w, h, colors, planes, bpp, rid)
    _, w, h, colors, planes, bpp, rid = best
    data = icons[rid]
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return Image.open(io.BytesIO(data)).convert("RGBA")
    # a single-image .ico around the DIB so PIL can read it
    ico = struct.pack("<HHH", 0, 1, 1) + struct.pack("<BBBBHHII", w, h, colors, 0, planes, bpp, len(data), 22) + data
    return Image.open(io.BytesIO(ico)).convert("RGBA")


def main():
    logo = largest_icon(sys.argv[1])
    logo = logo.crop(logo.getbbox())
    size = 1024
    im = Image.new("RGBA", (size, size), (0, 0, 0, 255))
    k = size * 0.80 / max(logo.size)
    logo = logo.resize((max(1, int(logo.width * k)), max(1, int(logo.height * k))), Image.LANCZOS)
    im.alpha_composite(logo, ((size - logo.width) // 2, (size - logo.height) // 2))
    im.convert("RGB").save(sys.argv[2])  # app icons have no alpha
    print(f"icon {sys.argv[2]} from a {logo.size} logo")


if __name__ == "__main__":
    main()
