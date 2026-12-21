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
    CORE: """AuthorExchange AuthorMaps AuthorRemoval AuthorSources AuthorStyle AuthorTemplates LabelSearch PinyinData WorkbenchSearch ThemePicker ConstantLayers TextDiagnostics TextDiagnosticUI ThemeGuide ThemeStudioUI
        Coverage DataReload DebugTool Diagnostics Engine GlyphFallback Hooks IdAudit JsonCodec LiveSample
        LocalSnapshots LabelLayout LabelRenderer MapIndex MapMenu MapNames MapPan MapPicker ModIndex MyLabels Options
        PersonalEditor PersonalLabels Registry ThemeRegistry ThemeChoices Style StyleControls SymbolTracker TextLayout Theme ThemeData ThemeStore ThemeAssets ThemeControls Visibility MapVisibility
        WorkbenchUI CanvasText generated/ModLabelsData generated/TemplatesData generated/VanillaData
        generated/VanillaRewritesData generated/VanillaSites Locale""",
    PACKS: """CoverageAreas CoverageStore CanvasAnnotations CanvasArrange CanvasAssist CanvasColor CanvasController CanvasExport CanvasGeometry CanvasGestures CanvasHistory CanvasImport CanvasRegions CanvasLayers CanvasModel CanvasObjects CanvasOverview CanvasSources CanvasRenderer CanvasProperties CanvasScale CanvasShapes CanvasShare CanvasRuntime CanvasShareUI CanvasStore CanvasStroke CanvasStyles CanvasToolbar CanvasTutorial Json NoteOverlap PackChanges PackMaintenance PackDesk PackEditor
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
        # P3.15 theme assets live in the core mod and are validated as a
        # complete local resource tree.  Their names are still exact paths
        # under the mod media directory, so release inventory stays closed.
        if mod == CORE:
            root = base + "media/ui/cml/"
            icons = """arrow check chevron_down chevron_right close copy edit eraser export eye eye_off filter help info layers lock more palette pencil pin plus rect redo refresh search select tag text trash undo unlock warning
                line polyline polygon ellipse circle triangle regular square note number callout marquee styles smartSnap guides measure""".split()
            names.update(root + f"icons/{size}/{icon}.png" for icon in icons for size in (16, 24, 32))
            names.update(root + path for path in """emblems/compass.png
                emblems/obsidian_mark.png
                emblems/stealth_reticle.png
                emblems/wax_seal.png
                frames/frame_atlas_dark_b42_9patch.png
                frames/frame_atlas_light_b42_9patch.png
                frames/frame_obsidian_b42_9patch.png
                frames/frame_stealth_b42_9patch.png
                frames/frame_tintable_fill_b42_9patch.png
                frames/frame_tintable_border_b42_9patch.png
                textures/tex_atlas_dark.png
                textures/tex_obsidian.png
                textures/tex_parchment.png
                widgets/btn_round_b42_9patch.png
                widgets/modal_shadow_b42_9patch.png
                widgets/pill_track_b42_9patch.png
                widgets/toggle_knob_24.png""".split())
        for lang in ("CN", "EN"):
            directory = base + f"media/lua/shared/Translate/{lang}/"
            names.update({directory + "UI.json", directory + "Mod.json"})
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
