#!/usr/bin/env python3
"""
Sync in-game drafted mod map big labels into data/mods.json and rebuild all generated files.

Reads drafts written by CustomMapLabels' in-game Author Workbench:
  - %USERPROFILE%/Zomboid/mod_storage/custommaplabels/draft_mod_labels.json (B42 ModStorage)
  - %USERPROFILE%/Zomboid/Lua/CustomMapLabels/draft_mod_labels.json (legacy fallback)

Merges safely into data/mods.json, runs tools/validate.py and tools/build.py,
archives processed drafts under tools/.draft_archive/, and clears the draft queue
idempotently so re-running never duplicates entries.

Strictly kept under tools/ (NEVER inside src/ so it is never uploaded to Steam Workshop).
"""

from __future__ import annotations

import argparse
import json
import os
import re
from contextlib import ExitStack
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parent.parent
DATA_MODS_PATH = REPO_ROOT / "data" / "mods.json"
VALIDATE_SCRIPT = REPO_ROOT / "tools" / "validate.py"
BUILD_SCRIPT = REPO_ROOT / "tools" / "build.py"
ARCHIVE_DIR = REPO_ROOT / "tools" / ".draft_archive"


def normalize_mod_id(mod_id: str) -> str:
    return re.sub(r"[^A-Za-z0-9]", "", mod_id or "").lower()


def default_draft_paths() -> list[Path]:
    home = Path.home()
    return [
        home / "Zomboid" / "mod_storage" / "custommaplabels" / "drafts",
        home / "Zomboid" / "mod_storage" / "custommaplabels" / "draft_mod_labels.json",
        home / "Zomboid" / "Lua" / "CustomMapLabels" / "draft_mod_labels.json",
    ]


def _normalize_newlines(text: str) -> str:
    return text.replace("\r\n", "\n").replace("\r", "\n").strip()


def is_independent_draft_ready(json_path: Path) -> bool:
    """Verify companion .ready marker exists and matches normalized payload length (I4)."""
    ready_path = json_path.with_suffix(".ready")
    if not ready_path.exists() or not ready_path.is_file():
        return False
    try:
        marker = ready_path.read_text(encoding="utf-8-sig").strip()
    except OSError:
        return False
    if not marker.startswith("ready:"):
        return False
    expected_len_str = marker[len("ready:"):].strip()
    if not expected_len_str.isdigit():
        return False
    try:
        payload_text = json_path.read_text(encoding="utf-8-sig")
    except OSError:
        return False
    norm = _normalize_newlines(payload_text)
    return len(norm.encode("utf-8")) == int(expected_len_str)


def _draft_order(path: Path) -> tuple[int, int, int, str]:
    # Numeric ordering matters for edits and removal queued in the same ms.
    match = re.fullmatch(r"draft_([0-9]+)_([0-9]+)", path.stem)
    return (0, int(match[1]), int(match[2]), path.name) if match else (1, 0, 0, path.name)


def collect_draft_sources(draft_paths: list[Path]) -> list[tuple[Path, bool]]:
    """Returns list of (file_path, is_independent_batch_file).
    Independent draft_*.json files in drafts/ are only returned once their companion .ready marker is valid.
    """
    sources: list[tuple[Path, bool]] = []
    for p in draft_paths:
        if p.is_dir():
            for child in sorted(p.glob("draft_*.json"), key=_draft_order):
                if child.is_file() and is_independent_draft_ready(child):
                    sources.append((child, True))
        elif p.exists() and p.is_file():
            sources.append((p, False))
    return sources


def _atomic_write_text(dest: Path, text: str) -> None:
    """Write via same-directory temp file + os.replace so cross-volume archives are crash-safe."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.parent / f".{dest.name}.{os.getpid()}.tmp"
    with tmp.open("w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)
        fh.flush()
        os.fsync(fh.fileno())
    os.replace(str(tmp), str(dest))


def _claim_independent_draft(src_json: Path) -> tuple[Path, Path, Path, Path] | None:
    """Atomically claim a ready independent draft on the SAME volume via os.replace into drafts/.claiming/."""
    src_ready = src_json.with_suffix(".ready")
    claim_dir = src_json.parent / ".claiming"
    claim_dir.mkdir(parents=True, exist_ok=True)
    tag = f"{os.getpid()}_{int(time.time() * 1000)}"
    claimed_ready = claim_dir / f"{tag}_{src_ready.name}"
    claimed_json = claim_dir / f"{tag}_{src_json.name}"
    try:
        # Claim .ready FIRST via atomic same-volume os.replace so no concurrent scanner touches src_json!
        os.replace(str(src_ready), str(claimed_ready))
    except FileNotFoundError:
        return None
    try:
        os.replace(str(src_json), str(claimed_json))
    except Exception:
        # Restore .ready if claiming .json failed
        try:
            if claimed_ready.exists() and not src_ready.exists():
                os.replace(str(claimed_ready), str(src_ready))
        except OSError:
            pass
        raise
    return (src_json, src_ready, claimed_json, claimed_ready)


def _release_claimed_drafts(claimed_list: list[tuple[Path, Path, Path, Path]]) -> None:
    """Restore claimed independent drafts back to drafts/ on rollback (payload first, then .ready!)."""
    for src_json, src_ready, claimed_json, claimed_ready in reversed(claimed_list):
        try:
            if claimed_json.exists() and not src_json.exists():
                os.replace(str(claimed_json), str(src_json))
            if claimed_ready.exists() and not src_ready.exists():
                os.replace(str(claimed_ready), str(src_ready))
        except OSError as exc:
            print(f"[WARN] Failed to restore claimed draft {src_json}: {exc}", file=sys.stderr)


def _unique_fields(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate draft field: {key!r}")
        result[key] = value
    return result


def _records(value: Any) -> list[dict[str, Any]]:
    if not isinstance(value, list) or any(not isinstance(row, dict) for row in value):
        raise ValueError("Expected a complete list of draft objects")
    return value


def _author_batch(batch: dict[str, Any], raw: str) -> list[dict[str, Any]]:
    if set(batch) != {"format", "sources", "drafts"} or batch["format"] != "CML_AUTHOR_BATCH_V1":
        raise ValueError("Unsupported or incomplete CML author batch")
    rows = _records(batch["drafts"])
    sources = batch["sources"]
    if (not isinstance(sources, list) or len(rows) != len(sources) or not 1 <= len(rows) <= 64
            or len(raw.encode("utf-8")) > 131072):
        raise ValueError("Invalid CML author batch size or source count")
    previous = None
    for source in sources:
        match = isinstance(source, str) and re.fullmatch(
            r"draft_(0|[1-9][0-9]{0,19})_(0|[1-9][0-9]{0,11})", source
        )
        if not match:
            raise ValueError("Invalid author draft source")
        order = int(match[1]), int(match[2])
        if previous is not None and order <= previous:
            raise ValueError("Duplicate or unordered author draft source")
        previous = order
    return rows


def parse_draft_file(path: Path) -> list[dict[str, Any]]:
    raw = path.read_text(encoding="utf-8-sig").strip()
    if not raw:
        return []
    try:
        parsed = json.loads(raw, object_pairs_hook=_unique_fields)
    except json.JSONDecodeError:
        # Legacy JSON Lines requires one complete record per nonempty line.
        # Never salvage the middle of a broken array or an exchange envelope.
        lines = [line.strip() for line in raw.splitlines() if line.strip()]
        if len(lines) < 2 or not all(line.startswith("{") and line.endswith("}") for line in lines):
            raise
        records = _records([json.loads(line, object_pairs_hook=_unique_fields) for line in lines])
        if any({"format", "sources", "drafts"}.intersection(row) for row in records):
            raise ValueError("Nested batches are not JSON Lines drafts")
        return records
    if isinstance(parsed, list):
        return _records(parsed)
    if not isinstance(parsed, dict):
        raise ValueError("Invalid draft document")
    if "format" in parsed or "sources" in parsed:
        return _author_batch(parsed, raw)
    if "drafts" in parsed:
        return _records(parsed["drafts"])
    return [parsed]


def normalize_draft_record(rec: dict[str, Any]) -> dict[str, Any]:
    if __package__:
        from .validate import check_label_style, LABEL_STYLE_LIMITS
    else:
        from validate import check_label_style, LABEL_STYLE_LIMITS

    if "action" in rec:
        raise ValueError(f"Unsupported draft action: {rec['action']!r}")
    logical_id = str(rec.get("id", "")).strip()
    if not logical_id or not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", logical_id):
        raise ValueError(f"Invalid draft logical id: {logical_id!r}")

    scope = rec.get("scope", "mod")
    if scope not in ("mod", "vanilla", "extra"):
        raise ValueError(f"Unknown label scope: {scope!r}")
    raw_mod_ids = rec.get("modIds")
    if isinstance(raw_mod_ids, str):
        raw_mod_ids = [raw_mod_ids]
    if not isinstance(raw_mod_ids, list):
        raise ValueError(f"Draft '{logical_id}' missing modIds list")
    mod_ids = []
    for mid in raw_mod_ids:
        clean = str(mid).strip().lstrip("\\")
        if clean and clean not in mod_ids:
            mod_ids.append(clean)
    if not mod_ids and scope == "mod":
        raise ValueError(f"Draft '{logical_id}' has empty modIds")

    workshop_id = str(rec.get("workshopId", "") or "").strip()
    if workshop_id and not re.fullmatch(r"[0-9]+", workshop_id):
        raise ValueError(f"Draft '{logical_id}' has non-numeric workshopId: {workshop_id!r}")

    lbl = rec.get("label")
    if not isinstance(lbl, dict):
        raise ValueError(f"Draft '{logical_id}' missing label object")

    key = str(lbl.get("key", "")).strip()
    if not key.startswith("MapLabel_"):
        key = "MapLabel_" + key
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", key):
        raise ValueError(f"Draft '{logical_id}' has invalid label key: {key!r}")

    x = int(round(float(lbl["x"])))
    y = int(round(float(lbl["y"])))
    tpl_type = str(lbl.get("type", "Town")).strip() or "Town"
    scale = float(lbl.get("scale", 3.0))
    if not 0 < scale <= 50:
        raise ValueError(f"Draft '{logical_id}' has invalid scale: {scale!r}")

    text_obj = lbl.get("text") or {}
    text_en = str(text_obj.get("en", "") or "").strip()
    text_cn = str(text_obj.get("cn", "") or "").strip()
    if not text_en and not text_cn:
        raise ValueError(f"Draft '{logical_id}' label '{key}' has empty en/cn text")
    if not text_en:
        text_en = text_cn
    if not text_cn:
        text_cn = text_en

    name_obj = rec.get("name") or {}
    name_en = str(name_obj.get("en", "") or "").strip() or text_en
    name_cn = str(name_obj.get("cn", "") or "").strip() or text_cn

    clean_label: dict[str, Any] = {
        "key": key,
        "x": x,
        "y": y,
        "type": tpl_type,
        "scale": scale,
        "text": {"en": text_en, "cn": text_cn},
    }
    check_label_style(lbl, draft=True)
    clean_label.update({k: lbl[k] for k in LABEL_STYLE_LIMITS if k in lbl})

    return {
        "scope": scope,
        "id": logical_id,
        "name": {"en": name_en, "cn": name_cn},
        "workshopId": workshop_id,
        "modIds": mod_ids,
        "label": clean_label,
    }


_SNAPSHOT_FIELDS = {
    "key", "type", "x", "y", "text", "scale", "rotation", "anchorX", "anchorY", "minZoom",
    "maxZoom", "r", "g", "b", "a", "layerID", "userDefined", "applyZoom", "matchPerspective",
}


def _remove_label(target: Any, rec: dict[str, Any], scope: str) -> None:
    """A removal must match the exact owner, key and visible before-image."""
    owner, before = rec.get("id"), rec.get("before")
    if (rec.get("scope") != scope or not isinstance(owner, str) or not owner
            or not isinstance(before, dict) or type(rec.get("last")) is not bool
            or not {"key", "type", "x", "y", "text"} <= before.keys()
            or before.keys() - _SNAPSHOT_FIELDS):
        raise ValueError("Incomplete label removal draft")
    key = before["key"]
    if not isinstance(key, str) or not re.fullmatch(r"MapLabel_[A-Za-z0-9_]+", key):
        raise ValueError("Invalid label removal key")
    if scope == "vanilla":
        site = target["sites"].get(owner)
        if (not site or rec.get("sourceKey") != site["sourceKey"]
                or key != f"MapLabel_CML_Vanilla_{owner}" or rec["last"]):
            raise ValueError(f"Invalid native removal {owner!r}")
        current = target["overrides"].get(owner)
        if current is None:
            return
    else:
        owners = [group for group in target if group["id"] == owner]
        if len(owners) != 1:
            raise ValueError(f"Unknown or ambiguous label owner {owner!r}")
        group = owners[0]
        labels = group["labels"]
        hits = [label for label in labels if label["key"] == key]
        if not hits:
            return
        if len(hits) != 1 or rec["last"] != (len(labels) == 1):
            raise ValueError(f"Ambiguous or changed label group {owner!r}/{key}")
        current = hits[0]
    projected = {k: v for k, v in current.items() if k in _SNAPSHOT_FIELDS}
    if set(projected) != set(before):
        raise ValueError(f"Changed label fields {owner!r}/{key}")
    for field, value in projected.items():
        other = before[field]
        if type(value) in (int, float) and type(other) in (int, float):
            # Generated Lua rounds floating-point values to six places.
            matches = other == value or other == round(value, 6)
        else:
            matches = type(value) is type(other) and value == other
        if not matches:
            raise ValueError(f"Stale removal {owner!r}/{key}: {field}")
    if scope == "vanilla":
        del target["overrides"][owner]
    else:
        labels.remove(current)
        if not labels:
            group["allowEmptyLabels"] = True


def merge_drafts_into_mods(
    mods: list[dict[str, Any]], drafts: list[dict[str, Any]]
) -> tuple[list[dict[str, Any]], dict[str, int]]:
    merged = json.loads(json.dumps(mods, ensure_ascii=False))
    stats = {
        "mods_added": 0,
        "mods_updated": 0,
        "labels_added": 0,
        "labels_updated": 0,
        "removals": 0,
    }

    for raw_rec in drafts:
        if raw_rec.get("action") == "deleteLabel":
            _remove_label(merged, raw_rec, "mod")
            stats["removals"] += 1
            continue
        rec = normalize_draft_record(raw_rec)
        if rec["scope"] != "mod":
            raise ValueError("Native drafts cannot be merged into mods.json")
        # Workshop items may ship several independent maps. Even a single
        # current hit is ambiguous when adding the second map to a catalog.
        ids = set(rec["modIds"])
        norms = {normalize_mod_id(mid) for mid in ids} - {""}
        matches = []
        for entry in merged:
            aliases = entry.get("modIds", [])
            if (entry.get("id") == rec["id"] or ids.intersection(aliases)
                    or norms.intersection(normalize_mod_id(mid) for mid in aliases)):
                matches.append(entry)
        if len(matches) > 1:
            raise ValueError(f"Conflicting logical ID and Mod IDs for draft {rec['id']!r}")
        target_mod = matches[0] if matches else None

        if target_mod is None:
            new_entry: dict[str, Any] = {
                "id": rec["id"],
                "name": rec["name"],
                "workshopId": rec["workshopId"],
                "modIds": rec["modIds"],
                "labels": [rec["label"]],
            }
            merged.append(new_entry)
            stats["mods_added"] += 1
            stats["labels_added"] += 1
        else:
            stats["mods_updated"] += 1
            existing_mod_ids = target_mod.setdefault("modIds", [])
            existing_norms = {normalize_mod_id(m) for m in existing_mod_ids}
            for mid in rec["modIds"]:
                if normalize_mod_id(mid) not in existing_norms:
                    existing_mod_ids.append(mid)
                    existing_norms.add(normalize_mod_id(mid))

            if rec["workshopId"] and not target_mod.get("workshopId"):
                target_mod["workshopId"] = rec["workshopId"]

            labels = target_mod.setdefault("labels", [])
            updated_label = False
            for idx, existing_lbl in enumerate(labels):
                if existing_lbl.get("key") == rec["label"]["key"]:
                    # I4: Field-level update preserves existing custom styles (rotation, anchor, color, zoom, etc.)!
                    merged_lbl = dict(existing_lbl)
                    merged_lbl.update(rec["label"])
                    labels[idx] = merged_lbl
                    stats["labels_updated"] += 1
                    updated_label = True
                    break
            if not updated_label:
                labels.append(rec["label"])
                target_mod.pop("allowEmptyLabels", None)
                stats["labels_added"] += 1

    return merged, stats


def run_repo_tool(script_path: Path) -> None:
    proc = subprocess.run(
        [sys.executable, str(script_path)],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
    )
    if proc.stdout:
        print(proc.stdout.rstrip())
    if proc.returncode != 0:
        if proc.stderr:
            print(proc.stderr.rstrip(), file=sys.stderr)
        raise RuntimeError(f"{script_path.name} failed with exit code {proc.returncode}")


def _archive_merged(marker: Path, archive_dir: Path) -> None:
    """The claim filename is a stable archive key across process restarts."""
    payload = marker.with_suffix(".json")
    dest = archive_dir / payload.name
    if payload.exists():
        _atomic_write_text(dest, payload.read_text(encoding="utf-8"))
        payload.unlink()
    elif not dest.is_file():
        raise FileNotFoundError(f"Missing merged draft and archive for {marker}")
    marker.unlink()


def _recover_claims(directory: Path, archive_dir: Path) -> None:
    claims = directory / ".claiming"
    for marker in sorted(claims.glob("*.merged")):
        _archive_merged(marker, archive_dir)
    # A previous process exited before commit (possibly between the two renames).
    # Never replace a newer file that happens to have the same name.
    for marker in sorted(claims.glob("*.ready")):
        match = re.fullmatch(r"\d+_\d+_(draft_.+)\.ready", marker.name)
        if not match:
            continue
        src = directory / (match[1] + ".json")
        payload = marker.with_suffix(".json")
        ready = src.with_suffix(".ready")
        if ready.exists() or (src.exists() and payload.exists()):
            raise FileExistsError(f"Cannot safely recover draft {marker}")
        if payload.exists():
            os.replace(payload, src)
        if not src.is_file():
            raise FileNotFoundError(f"Missing claimed draft for {marker}")
        os.replace(marker, ready)


def sync_once(
    draft_paths: list[Path],
    mods_path: Path = DATA_MODS_PATH,
    archive_dir: Path = ARCHIVE_DIR,
    run_build: bool = True,
    dry_run: bool = False,
) -> dict[str, int] | None:
    # Only recover abandoned claims. OS locks are released even on process exit.
    with ExitStack() as handles:
        if not dry_run:
            directories = sorted({p.resolve() for p in draft_paths if p.is_dir()})
            for directory in directories:
                guard = handles.enter_context((directory / ".sync.lock").open("a+b"))
                if os.name == "nt":
                    import msvcrt
                    guard.seek(0)
                    msvcrt.locking(guard.fileno(), msvcrt.LK_NBLCK, 1)
                else:
                    import fcntl
                    fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
            for directory in directories:
                _recover_claims(directory, archive_dir)
        return _sync_once_locked(draft_paths, mods_path, archive_dir, run_build, dry_run)


def _sync_once_locked(
    draft_paths: list[Path],
    mods_path: Path = DATA_MODS_PATH,
    archive_dir: Path = ARCHIVE_DIR,
    run_build: bool = True,
    dry_run: bool = False,
) -> dict[str, int] | None:
    discovered = collect_draft_sources(draft_paths)
    if not discovered:
        return None

    found_drafts: list[tuple[Path, bool, list[dict[str, Any]], tuple[Path, Path, Path, Path] | None]] = []
    claimed_independent: list[tuple[Path, Path, Path, Path]] = []

    try:
        for p, is_independent in discovered:
            if is_independent and not dry_run:
                claimed = _claim_independent_draft(p)
                if claimed is None:
                    continue
                claimed_independent.append(claimed)
                read_path = claimed[2]
            else:
                claimed = None
                read_path = p

            # Never empty a game-side export receipt or a source with an
            # independent ready marker when --input is pointed at it directly.
            if not is_independent and not dry_run and p.with_suffix(".ready").exists():
                raise ValueError("Use a separate copy of the draft file without its .ready marker")
            recs = parse_draft_file(read_path)
            if recs:
                found_drafts.append((p, is_independent, recs, claimed))
            elif claimed is not None:
                # Empty ready draft file - retire cleanly after claim
                claimed[2].unlink(missing_ok=True)
                claimed[3].unlink(missing_ok=True)
                claimed_independent.remove(claimed)

        if not found_drafts:
            return None

        all_recs = [r for _, _, recs, _ in found_drafts for r in recs]
        by_scope: dict[str, list[dict[str, Any]]] = {"mod": [], "extra": [], "vanilla": []}
        for record in all_recs:
            scope = record.get("scope", "mod")
            if scope not in by_scope:
                raise ValueError(f"Unknown label scope: {scope!r}")
            by_scope[scope].append(record)

        # Resolve every target before changing any file. Native records never
        # participate in alias/workshop matching, even in a mixed draft batch.
        originals: dict[Path, str] = {}
        updates: dict[Path, Any] = {}

        def read_data(path: Path) -> Any:
            originals[path] = path.read_bytes().decode("utf-8")
            return json.loads(originals[path])

        merged, stats = merge_drafts_into_mods(read_data(mods_path), by_scope["mod"])
        if by_scope["mod"]:
            updates[mods_path] = merged
        for scope, filename in (("extra", "vanilla_extra.json"), ("vanilla", "vanilla_sites.json")):
            if not by_scope[scope]:
                continue
            path = mods_path.with_name(filename)
            target = read_data(path)
            for raw in by_scope[scope]:
                if raw.get("action") == "deleteLabel":
                    _remove_label(target, raw, scope)
                    stats["removals"] += 1
                    continue
                rec = normalize_draft_record(raw)
                owner, lbl = rec["id"], rec["label"]
                if scope == "vanilla":
                    if owner not in target["sites"] or lbl["key"] != f"MapLabel_CML_Vanilla_{owner}":
                        raise ValueError(f"Unknown or mismatched native site {owner!r}")
                    target["overrides"].setdefault(owner, {}).update(lbl)
                else:
                    matches = [item for group in target if group["id"] == owner
                               for item in group["labels"] if item["key"] == lbl["key"]]
                    if len(matches) != 1:
                        raise ValueError(f"Unknown or ambiguous vanilla extra {owner!r}/{lbl['key']}")
                    matches[0].update(lbl)
                stats["labels_updated"] += 1
            updates[path] = target

        if dry_run:
            print(f"[DRY-RUN] Would merge {len(all_recs)} draft(s): {stats}")
            return stats

        written = []
        try:
            for path, value in updates.items():
                text = json.dumps(value, ensure_ascii=False, indent=2) + "\n"
                if "\r\n" in originals[path]:
                    text = text.replace("\n", "\r\n")
                _atomic_write_text(path, text)
                written.append(path)
            if run_build:
                run_repo_tool(VALIDATE_SCRIPT)
                run_repo_tool(BUILD_SCRIPT)
        except Exception:
            for path in reversed(written):
                _atomic_write_text(path, originals[path])
            raise
    except Exception:
        if claimed_independent:
            _release_claimed_drafts(claimed_independent)
        raise

    # Archive processed drafts & retire source files safely (I4):
    #   * Independent per-draft files: already atomically claimed on source volume; write crash-safe
    #     archive copy into archive_dir via temp+os.replace, THEN unlink source-volume .claiming/ files!
    #   * Legacy single-file queue: re-reads and trims ONLY the processed prefix, preserving any concurrent tail!
    # Commit on the source volume BEFORE touching the archive volume. Failed
    # copies are retried as archive-only work, never as a new merge/build.
    for _, _, _, ready in claimed_independent:
        os.replace(ready, ready.with_suffix(".merged"))
    ts = datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    archive_file = archive_dir / f"drafts_{ts}.json"
    _atomic_write_text(archive_file, json.dumps(all_recs, ensure_ascii=False, indent=2) + "\n")

    for src_path, is_independent, processed_recs, claimed in found_drafts:
        if is_independent and claimed is not None:
            _archive_merged(claimed[3].with_suffix(".merged"), archive_dir)
            continue

        try:
            current_recs = parse_draft_file(src_path) if src_path.exists() else []
        except Exception as exc:
            print(
                f"[WARN] Could not re-read {src_path} after build ({exc}); preserving file untouched.",
                file=sys.stderr,
            )
            continue

        n_proc = len(processed_recs)
        if len(current_recs) >= n_proc and current_recs[:n_proc] == processed_recs:
            remaining = current_recs[n_proc:]
            if remaining:
                lines = [json.dumps(r, ensure_ascii=True, separators=(",", ":")) for r in remaining]
                src_path.write_text("[\n  " + ",\n  ".join(lines) + "\n]\n", encoding="utf-8")
                print(f"[INFO] Preserved {len(remaining)} newly appended draft(s) in {src_path} for next sync.")
            else:
                src_path.write_text("[]\n", encoding="utf-8")
        else:
            print(
                f"[WARN] {src_path} changed concurrently during build; preserving file untouched for idempotent retry.",
                file=sys.stderr,
            )

    print(
        f"[OK] Synced {len(all_recs)} draft(s): "
        f"+{stats['mods_added']} new mod(s), ~{stats['mods_updated']} updated mod(s), "
        f"+{stats['labels_added']} new label(s), ~{stats['labels_updated']} updated label(s), "
        f"{stats['removals']} removal request(s)."
    )
    print(f"[OK] Archived drafts to {archive_file}")
    return stats


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Sync in-game CML mod map label drafts into data/mods.json and rebuild."
    )
    parser.add_argument(
        "--input",
        type=Path,
        default=None,
        help="Explicit path to draft_mod_labels.json (overrides default Zomboid mod_storage lookup).",
    )
    parser.add_argument(
        "--watch",
        action="store_true",
        help="Continuously watch draft_mod_labels.json and auto-sync & build whenever new drafts arrive.",
    )
    parser.add_argument(
        "--interval",
        type=float,
        default=2.0,
        help="Polling interval in seconds for --watch mode (default: 2.0).",
    )
    parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Preview changes without writing data/mods.json or clearing drafts.",
    )
    args = parser.parse_args()

    paths = [args.input] if args.input else default_draft_paths()

    if not args.watch:
        res = sync_once(paths, dry_run=args.dry_run)
        if res is None:
            print("[INFO] No pending drafts found in:")
            for p in paths:
                print(f"  - {p}")
        return 0

    print("[WATCH] Watching for in-game CML mod label drafts (Ctrl+C to stop):")
    for p in paths:
        print(f"  - {p}")
    try:
        while True:
            try:
                sync_once(paths, dry_run=args.dry_run)
            except Exception as exc:
                print(f"[ERROR] Sync failed (drafts preserved for retry): {exc}", file=sys.stderr)
            time.sleep(max(0.5, args.interval))
    except KeyboardInterrupt:
        print("\n[WATCH] Stopped.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
