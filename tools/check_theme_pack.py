"""Check a staged B42 community theme without importing its code or fetching URLs.

python -B tools/check_theme_pack.py path/to/42 --provider Author --credits credits.json
The separate review file maps each manifest PNG path to
{"source": "creator or source URL", "license": "SPDX ID or permission record"}.
Do not add these keys to the runtime theme manifest.
"""
from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
import re
import stat
import struct
import sys
import zlib

MANIFEST = "media/cml/themes.json"
BASES = {"obsidian", "atlas_dark", "atlas_light", "stealth"}
RESERVED = BASES | {"classic_vanilla", "cml", "custommaplabels", "custommaplabels_packs"}
SLOTS = {"ninePatchFrame": 129, "bgTexture": 512, "panelBackdropSprite": 1024,
         "emblemBadge": 256, "watermark": 512}
COLORS = set(("canvas content1 content2 content3 content4 borderSubtle borderStrong fgPrimary "
              "fgSecondary fgMuted accent accentFg primaryBtnBg primaryBtnFg success warning danger info").split())
MAX_PIXELS = 2_097_152
MAX_BYTES = 1200 * 1024
LIMITS = ("Scope: themes.json and the provider's PNG tree only. No script, mod.info, "
          "license authenticity, in-game lookup or rendering verification. "
          "Use a stationary local staging tree. RGB8 only for backgrounds, otherwise RGBA8. "
          "Non-interlaced IHDR/IDAT/IEND only. Manifest plus unique PNGs < 1200 KiB, "
          "at most 2,097,152 referenced pixels.")


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def ordinary(path, directory):
    info = path.lstat()
    require(not (getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)
            and not stat.S_ISLNK(info.st_mode), f"link or reparse point: {path}")
    if directory:
        require(stat.S_ISDIR(info.st_mode), f"expected directory: {path}")
    else:
        require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1, f"not a private regular file: {path}")
    return info


def checked_path(path, directory=False):
    require(".." not in path.parts, f"parent traversal: {path}")
    path = path.absolute()
    for parent in reversed(path.parents):
        ordinary(parent, True)
    ordinary(path, directory)
    return path


def child(parent, name, *, directory=True, optional=False):
    # Check every ancestor before looking into it, also on case-insensitive
    # hosts where a mismatched spelling could otherwise ship undetected.
    found = None
    for entry in parent.iterdir():
        if entry.name.casefold() == name.casefold():
            require(entry.name == name and found is None, f"path case mismatch: {entry}")
            ordinary(entry, directory)
            found = entry
    require(found is not None or optional, f"missing {parent / name}")
    return found


def read(path, limit):
    require(ordinary(path, False).st_size <= limit, f"file budget: {path}")
    with path.open("rb") as stream:
        data = stream.read(limit + 1)
    require(len(data) <= limit, f"file budget: {path}")
    return data


def parse(raw):
    def unique(pairs):
        obj = {}
        for k, v in pairs:
            require(k not in obj, f"duplicate JSON key {k!r}")
            obj[k] = v
        return obj

    def invalid(value):
        raise ValueError(f"non-finite JSON number {value}")

    try:
        return json.loads(raw.decode("utf-8-sig"), object_pairs_hook=unique, parse_constant=invalid)
    except RecursionError as exc:
        raise ValueError("JSON nesting too deep") from exc


def integer(n, hi):
    return type(n) in (int, float) and 1 <= n <= hi and int(n) == n


def matches(pattern, value):
    return isinstance(value, str) and re.fullmatch(pattern, value) is not None


def declarations(raw, owner):
    require(matches(r"[a-z0-9][a-z0-9_-]{0,47}", owner) and owner not in RESERVED, "provider")
    text = raw.decode("utf-8").replace("\r\n", "\n").replace("\r", "\n")
    text = text.removesuffix("\n")
    require(len(text.encode("utf-16-le")) <= 65536 and text.count("\n") < 2048, "manifest length")
    doc = parse(raw)
    require(type(doc) is dict and set(doc) == {"format", "presets"} and doc["format"] == "CML_THEMES_V1",
            "manifest format")
    defs = doc["presets"]
    require(type(defs) is list and 1 <= len(defs) <= 16, "presets count")
    seen, assets, pixels, dimensions = set(), [], 0, {}
    required = {"id", "version", "basePreset", "nameKey"}
    for item in defs:
        require(type(item) is dict and required <= item.keys() <= required | {
                    "assets", "colors", "density", "panelOpacity", "sourceProfiles"},
                "preset fields")
        key = item["id"]
        require(matches(re.escape(owner) + r"\.[a-z0-9][a-z0-9_-]{0,39}", key)
                and len(key) <= 80 and key not in seen, "invalid or duplicate preset ID")
        seen.add(key)
        require(integer(item["version"], 999999) and item["basePreset"] in tuple(BASES), "version/base")
        require(matches(r"UI_CML_Theme_[A-Za-z0-9_]+", item["nameKey"]) and len(item["nameKey"]) <= 100, "nameKey")
        require(item.get("density", "standard") in ("compact", "standard", "comfortable"), "density")
        opacity = item.get("panelOpacity", 1)
        require(type(opacity) in (int, float) and 0 <= opacity <= 1 and math.isfinite(opacity), "opacity")
        colors = item.get("colors", {})
        require(type(colors) is dict and colors.keys() <= COLORS and
                all(matches(r"#[0-9a-fA-F]{6}", color) for color in colors.values()), "colors")
        if "sourceProfiles" in item:
            profiles = item["sourceProfiles"]
            require(type(profiles) is dict and profiles.keys() == {"vanilla", "mod"}, "sourceProfiles")
            for name, profile in profiles.items():
                require(type(profile) is dict and profile.keys() == {"followMapColor", "textColor", "haloColor"}
                        and type(profile["followMapColor"]) is bool
                        and all(matches(r"#[0-9a-fA-F]{6}", profile[k]) for k in ("textColor", "haloColor")),
                        f"sourceProfiles.{name}")
        slots = item.get("assets", {})
        require(type(slots) is dict and slots.keys() <= SLOTS.keys(), "asset slots")
        for slot, asset in slots.items():
            require(type(asset) is dict and asset.keys() == {"path", "width", "height"}, "asset fields")
            path = asset["path"]
            require(matches("media/ui/" + re.escape(owner) + r"/(?:[a-z0-9_-]+/)*[a-z0-9_-]+\.png", path)
                    and len(path) <= 160, f"unsafe asset path {path!r}")
            w, h = asset["width"], asset["height"]
            require(integer(w, SLOTS[slot]) and integer(h, SLOTS[slot]), f"dimensions: {path}")
            require(dimensions.setdefault(path, (w, h)) == (w, h), f"conflicting dimensions: {path}")
            if slot == "ninePatchFrame":
                require(w == h == 129 and path.endswith("_b42_9patch.png"), f"frame: {path}")
            pixels += int(w * h)
            require(pixels <= MAX_PIXELS, "pixel budget")
            assets.append((path, slot, int(w), int(h)))
    return len(defs), assets, pixels


def paeth(a, b, c):
    da, db, dc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
    if da <= db and da <= dc:
        return a
    return b if db <= dc else c


def decode_png(raw, w, h, slot):
    """Decode only the static 8-bit PNG subset shipped by the B42 asset pipeline."""
    require(slot in SLOTS and integer(w, SLOTS[slot]) and integer(h, SLOTS[slot]), "PNG dimension limit")
    require(raw.startswith(b"\x89PNG\r\n\x1a\n") and len(raw) <= MAX_BYTES, "PNG signature or size")
    pos, channels, compressed, ended = 8, 0, bytearray(), False
    while pos < len(raw):
        require(pos + 12 <= len(raw), "truncated PNG chunk")
        size, kind = struct.unpack_from(">I4s", raw, pos)
        end = pos + 8 + size
        require(end + 4 <= len(raw), "truncated PNG data")
        require(zlib.crc32(raw[pos+4:end]) == int.from_bytes(raw[end:end+4], "big"), "PNG CRC")
        data = raw[pos+8:end]
        pos = end + 4
        if not channels:
            require(kind == b"IHDR" and size == 13, "missing IHDR")
            x, y, depth, color, method, filt, interlace = struct.unpack(">IIBBBBB", data)
            require((x, y) == (w, h), "PNG dimensions differ from manifest")
            require((depth, method, filt, interlace) == (8, 0, 0, 0), "unsupported PNG encoding")
            require(color == 6 or (color == 2 and slot == "bgTexture"), "PNG alpha channel required")
            channels = 4 if color == 6 else 3
        elif kind == b"IDAT":
            compressed.extend(data)
        else:
            require(kind == b"IEND" and not size and pos == len(raw), "unexpected PNG chunk or trailing data")
            ended = True
    require(ended and compressed, "missing IDAT/IEND")
    stride = w * channels
    wanted = (stride + 1) * h
    stream = zlib.decompressobj()
    try:
        rows = stream.decompress(compressed, wanted + 1)
    except zlib.error as exc:
        raise ValueError("invalid PNG deflate") from exc
    require(len(rows) == wanted and stream.eof and not stream.unused_data and not stream.unconsumed_tail,
            "PNG deflate size or trailing stream")
    previous, alpha = bytearray(stride), bytearray()
    for start in range(0, wanted, stride + 1):
        mode = rows[start]
        require(mode <= 4, "PNG row filter")
        row = bytearray(rows[start+1:start+1+stride])
        if mode:
            for i, v in enumerate(row):
                a = row[i-channels] if i >= channels else 0
                b = previous[i]
                c = previous[i-channels] if i >= channels else 0
                predictor = a if mode == 1 else b if mode == 2 else (a+b)//2 if mode == 3 else paeth(a, b, c)
                row[i] = (v + predictor) & 255
        if channels == 4:
            alpha.extend(row[3::4])
        previous = row
    if slot == "ninePatchFrame":
        require(w == h == 129 and alpha[0] == 0, "nine-patch size or corner")
        for ruler in (alpha[1:w], alpha[w::w]):
            require(re.fullmatch(b"\x00+\xff+\x00+", ruler), "nine-patch requires one interior opaque stretch run")
        require(any(alpha[i] for i in range(w, len(alpha)) if i % w), "invisible nine-patch body")
    elif channels == 4:
        require(any(alpha), "empty alpha")
    return channels


def check_pack(root, provider, credits):
    require(matches(r"[A-Za-z0-9][A-Za-z0-9_-]{0,47}", provider) and provider.lower() not in RESERVED, "provider")
    owner = provider.lower()
    root = checked_path(Path(root), True)
    media = child(root, "media")
    manifest = child(child(media, "cml"), "themes.json", directory=False)
    raw = read(manifest, 131072)
    count, assets, pixels = declarations(raw, owner)
    expected = {entry[0] for entry in assets}
    sources = parse(read(checked_path(Path(credits)), 131072))
    require(type(sources) is dict and sources.keys() == expected, "credits must cover exactly the declared assets")
    for path, pair in sources.items():
        require(type(pair) is dict and pair.keys() == {"source", "license"} and
                all(isinstance(v, str) and v.strip() and v.isprintable() and len(v) <= 1024 for v in pair.values()),
                f"missing source/license: {path}")
    ui = child(media, "ui", optional=not expected)
    base = child(ui, owner, optional=not expected) if ui else None
    if base:
        pending = [base]
        files = set()
        while pending:
            directory = pending.pop()
            for entry in directory.iterdir():
                rel = entry.relative_to(root).as_posix()
                if stat.S_ISDIR(entry.lstat().st_mode):
                    ordinary(entry, True)
                    require(any(name.startswith(rel + "/") for name in expected), f"undeclared directory: {rel}")
                    pending.append(entry)
                else:
                    ordinary(entry, False)
                    require(rel in expected, f"undeclared file: {rel}")
                    files.add(rel)
        require(files == expected, "missing asset or path case mismatch")
    total = len(raw)
    cache = {}
    for path, slot, w, h in assets:
        if path not in cache:
            cache[path] = read(root / path, MAX_BYTES - total - 1)
            total += len(cache[path])
        try:
            decode_png(cache[path], w, h, slot)
        except ValueError as exc:
            raise ValueError(f"{path}: {exc}") from exc
    return {"presets": count, "files": len(expected), "bytes": total, "pixels": pixels}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("root", type=Path)
    parser.add_argument("--provider", required=True)
    parser.add_argument("--credits", type=Path, required=True)
    args = parser.parse_args()
    print(LIMITS)
    try:
        summary = check_pack(args.root, args.provider, args.credits)
    except (OSError, ValueError) as exc:
        print(f"REJECT: {exc}", file=sys.stderr)
        return 1
    print("PASS", json.dumps(summary, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
