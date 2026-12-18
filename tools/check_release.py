"""Validate the local two-mod payload. No installation, upload or game access."""
from __future__ import annotations

import argparse
import hashlib
import io
from pathlib import Path
import stat
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CORE = "CustomMapLabels"
PACKS = CORE + "_Packs"
MODULES = {
    CORE: """AuthorMaps AuthorRemoval AuthorSources AuthorStyle AuthorTemplates ConstantLayers
        Coverage DataReload DebugTool Diagnostics Engine Hooks IdAudit JsonCodec LiveSample
        LocalSnapshots MapIndex MapMenu MapNames MapPan MapPicker ModIndex MyLabels Options
        PersonalEditor PersonalLabels Registry Style StyleControls SymbolTracker TextLayout Theme Visibility
        WorkbenchUI generated/ModLabelsData generated/TemplatesData generated/VanillaData
        generated/VanillaRewritesData generated/VanillaSites""",
    PACKS: """CoverageAreas CoverageStore Json NoteOverlap PackChanges PackDesk PackEditor
        PackExporter PackGuide PackManager PackManagerUI PackSchema PackTools Packs_Bootstrap
        Packs_Options Packs_UIUtil SelectionTool Storage StyleEditor StylePreview""",
}


def expected_files() -> set[str]:
    names = {"preview.png"}
    for mod, modules in MODULES.items():
        base = mod + "/42/"
        names.update({base + "mod.info", base + "icon.png"})
        for n in range(1, 5 if mod == CORE else 2):
            names.add(base + f"poster{n}.png")
        for item in modules.split():
            folder, _, name = item.rpartition("/")
            prefix = folder + "/" if folder else ""
            names.add(base + f"media/lua/client/{prefix}CML_{name}.lua")
        for lang in ("CN", "EN"):
            directory = base + f"media/lua/shared/Translate/{lang}/"
            names.add(directory + "UI.json")
            if mod == CORE:
                names.add(directory + "MapLabel.json")
    return names


def validate_names(names: set[str]) -> None:
    expected = expected_files()
    if expected != names:
        raise ValueError(f"Unexpected: {sorted(names - expected)}. Missing: {sorted(expected - names)}")


def check_tree(root: Path) -> None:
    names = set()
    pending = [root]
    while pending:
        entry = pending.pop()
        info = entry.lstat()
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
            raise ValueError(f"Link or reparse point in payload: {entry}")
        if stat.S_ISDIR(info.st_mode):
            pending.extend(entry.iterdir())
        elif stat.S_ISREG(info.st_mode):
            names.add(entry.relative_to(root).as_posix())
        else:
            raise ValueError(f"Unexpected file type: {entry}")
    validate_names(names)


def snapshot(out: Path) -> None:
    """Use committed blobs only, and never replace an earlier candidate."""
    def git(*args: str) -> bytes:
        return subprocess.check_output(["git", *args], cwd=ROOT)

    commit = git("rev-parse", "HEAD").decode().strip()
    if git("status", "--porcelain", "--untracked-files=all", "--", "src"):
        raise ValueError("Commit the reviewed payload before archiving")
    data = git("archive", "--format=zip", commit, "src")
    rows = []
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        files = [f for f in archive.infolist() if not f.is_dir()]
        if archive.comment.decode() != commit or any(not f.filename.startswith("src/") for f in files):
            raise ValueError("Unexpected archive origin")
        validate_names({f.filename[4:] for f in files})
        for f in files:
            if stat.S_ISLNK(f.external_attr >> 16):
                raise ValueError("Refusing linked content")
            rows.append(f"{hashlib.sha256(archive.read(f)).hexdigest()}  {f.filename}")
    out.mkdir(parents=True, exist_ok=False)
    name = f"CML-{commit[:12]}-src.zip"
    (out / name).write_bytes(data)
    rows.insert(0, f"{hashlib.sha256(data).hexdigest()}  {name}")
    (out / "SHA256SUMS.txt").write_text("\n".join(rows) + "\n", encoding="utf-8")
    print(f"Verified {len(files)} files at {commit}\n{rows[0]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--snapshot", type=Path, help="new local folder for the committed src ZIP and SHA-256 list")
    args = parser.parse_args()
    check_tree(ROOT / "src")
    if args.snapshot:
        snapshot(args.snapshot)
    else:
        print(f"Release inventory OK ({len(expected_files())} files)")
