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
    CORE: """AuthorExchange AuthorMaps AuthorRemoval AuthorSources AuthorStyle AuthorTemplates LabelSearch PinyinData WorkbenchSearch ThemePicker ConstantLayers ResultCards TextDiagnostics TextDiagnosticUI ThemeGuide ThemeStudioUI
        Coverage DataReload DebugTool DialogFrame Diagnostics Engine GlyphFallback Hooks IdAudit JsonCodec LiveSample
        LocalSnapshots LabelLayout LabelRenderer MapText MapIndex MapMenu MapNames MapPan MapPicker ModIndex MyLabels Options
        PersonalEditor PersonalLabels Registry ThemeRegistry ThemeChoices Style StyleControls SymbolTracker TextLayout UIFonts Theme ThemeData ThemeStore ThemeAssets ThemeControls Visibility MapVisibility IconCatalog UnifiedMarkers
        WorkbenchUI WorkbenchWindow CanvasText CanvasFonts ProjectedFonts generated/ProjectedReed generated/ProjectedRice generated/ProjectedSlate generated/ModLabelsData generated/TemplatesData generated/VanillaData
        generated/VanillaRewritesData generated/VanillaSites Locale
        Palette
        DiagnosticIgnores PersonalBrowse""",
    PACKS: """CoverageAreas CoverageStore CanvasAnnotations CanvasArrange CanvasAssist CanvasColor CanvasController CanvasExport CanvasGeometry CanvasGestures CanvasHistory CanvasImport CanvasRegions CanvasLayers CanvasModel CanvasObjects CanvasOverview CanvasSources CanvasRenderer CanvasProjection MapSources NoteBridge NoteBridgeUI NoteBridgeWrite NoteLinks CanvasRows CanvasProperties CanvasScale CanvasShapes CanvasShare CanvasRuntime CanvasShareUI CanvasStore CanvasStroke CanvasStyles CanvasToolbar CanvasTutorial Guide GuideImport GuideLayer Json NoteOverlap PackChanges PackMaintenance PackDesk EditBanner PackEditor
        MixedExport ExportPreview ExportForm ExportReview PackConflicts ConflictUI PackExporter PackGuide PackManager PackManagerUI PackImportPreview PackSchema PackTools Packs_Bootstrap CanvasToolbarControls
        Packs_Options Packs_UIUtil SelectionTool Storage StyleEditor StylePreview
        CanvasInspector CanvasToolbarMenu
        CanvasPresetUI CanvasPresets CanvasFiles PackDraft PackSession NativeMigration generated/HDIconManifest PackDiffReview IconCatalogUI UnifiedMarkersUI
        ExportSources NativeImportUI""",
}


# Pin the reviewed four-face distribution as a unit. This also protects the
# page paths and glyph metrics inside the generated Lua and BMFont manifests.
# The original TTF and license bytes (including padding) must survive archiving.
FONT_MEDIA = CORE + "/42/media/"
FONT_SHA256 = {
    "cmlfonts/ink/face_0.png": "95a5d4a7ced8b61dc252921ab8aab6de5a21f841f7c7908e5b50f818fbde20ec",
    "cmlfonts/ink/face_1.png": "6ecb13816942399b30898b7878cd52671067f09ca2690af533ce708a522d9a29",
    "cmlfonts/ink/HarmonyOS_Sans_SC_Regular.ttf": "297b088424be212207df2ce8b98e335468b782aa6b96832af0b8b773d711e2b1",
    "cmlfonts/ink/LICENSE.txt": "b2ffec0e6269ee41c3b5fc0345ab37600b46d66ebea6c9c58ff37f517bdfa164",
    "cmlfonts/ink/SOURCE.txt": "d0c13c6bd28cbc5e86a821dfdde637b884b30369cff87f466ca65cc1df7b6ab0",
    "cmlfonts/reed/face.fnt": "df609338ab155937e583ef01da5f66798ac404757d2ce2037b351e9b9bbca8da",
    "cmlfonts/reed/face_0.png": "331b8a67b5538a233906610500d7be6bb71c8bcc5ff26729b3173e557e4be0c5",
    "cmlfonts/reed/face_1.png": "e56602bf3066e4c25155738697f5aa3d4cd2a0f8e391446f9a7cf07d27e03acf",
    "cmlfonts/reed/OFL.txt": "1a25e35da1031c6c3436fde545bb9cb5aca954e9873afe510c834b8b79bd21a0",
    "cmlfonts/reed/SOURCE.txt": "25c0957186d69954c8a121738769843cf25151c63e6f5cf2c534dc438cc70783",
    "cmlfonts/rice/face.fnt": "3c71af12d06cf2fabb786f2901c4c05e368bbc11c3bfe101e703272e9f1d34a4",
    "cmlfonts/rice/face_0.png": "cd7bd227990da6fe846c8ae30abb35d491674764b76d48db21218fa4760667e5",
    "cmlfonts/rice/face_1.png": "23e52d97e74472b4138e870b207a0817e4bf5b3d930bc44c69e09c13cbdad98d",
    "cmlfonts/rice/OFL.txt": "60a474c0652d9a01c62ce09177344fa7c5a54c90ae17d878cd1dd19c660b1534",
    "cmlfonts/rice/SOURCE.txt": "3170f7cd644f567490c8ff4750ae688815c4c5595ddb6fbe12ef2febe5860ff9",
    "cmlfonts/slate/build_fonts.py.txt": "29a42d06920a4a718ba3cfc4d0f6497c8ca5185ae3786eb1fe592009a6dd7589",
    "cmlfonts/slate/face.fnt": "6999243c6635b5b95446b6fedb30f5fa6963897920715b063fb5f91dbd7a9722",
    "cmlfonts/slate/face_0.png": "193cb599daccb2a7947f599550ca086e0a1b31a03d6ab604031adfcffabf2cf3",
    "cmlfonts/slate/face_1.png": "0e8253a885a5a6ea62ec26b86ab2da327b6f15c5c10bd6797ad3dbbe60c1ad42",
    "cmlfonts/slate/IPA_Font_License_Agreement_v1.0.txt": "4c84dd528ec3044638ec346fc1ee27cd1eb95dfc04cbc6a881b3ca7a7f517e54",
    "cmlfonts/slate/RESTORE.txt": "ae85a2f5be9a58de44278155a886a9665775da3856ff742f51050517e6e20afd",
    "cmlfonts/slate/SOURCE.txt": "2607b8c07cdb52ed7ec9e60b40a783b872077f6fc2f63b36258c9bc197af0f08",
    "lua/client/generated/CML_CanvasFontsData.lua": "c786a13273f37185f8d46a31a300328e4583039e5f3ae15d1deb9d373865ddb4",
}


def check_font_file(name: str, content: bytes) -> None:
    relative = name.removeprefix(FONT_MEDIA)
    if relative not in FONT_SHA256 or not name.startswith(FONT_MEDIA):
        raise ValueError(f"Unexpected built-in font file: {name}")
    if relative.endswith(".lua"):
        # The generated Lua follows the checkout's line-ending policy.
        content = content.replace(b"\r\n", b"\n")
    if hashlib.sha256(content).hexdigest() != FONT_SHA256[relative]:
        raise ValueError(f"Built-in font integrity check failed: {name}")


def expected_files() -> set[str]:
    names = {"preview.png"}
    names.update(FONT_MEDIA + path for path in FONT_SHA256)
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
                line polyline polygon ellipse circle triangle regular square note number callout marquee styles smartSnap guides measure
                guideList bracketNote verticalShop multi objects arrange clearSelection cycle group ungroup back closePath save tools whole selectedOnly rotate eyedropper""".split()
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
        if mod == PACKS:
            hd_root = Path(__file__).resolve().parents[1] / "src" / PACKS / "42" / "media" / "ui" / "cml" / "hdicons"
            if hd_root.exists():
                names.update((Path(PACKS) / "42" / "media" / "ui" / "cml" / "hdicons" / p.relative_to(hd_root)).as_posix()
                             for p in hd_root.rglob("*.png"))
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
    for relative in FONT_SHA256:
        name = FONT_MEDIA + relative
        check_font_file(name, (root / name).read_bytes())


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
        names = {f.filename[4:] for f in files}
        if len(names) != len(files):
            raise ValueError("Duplicate archive entries")
        validate_names(names)
        for f in files:
            if stat.S_ISLNK(f.external_attr >> 16):
                raise ValueError("Refusing linked content")
            content = archive.read(f)
            name = f.filename[4:]
            if name.removeprefix(FONT_MEDIA) in FONT_SHA256:
                check_font_file(name, content)
            rows.append(f"{hashlib.sha256(content).hexdigest()}  {f.filename}")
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
