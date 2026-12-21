#!/usr/bin/env python3
"""Static validator for PZ-CustomMapLabels v3.0 SSOT data/*.json."""

from __future__ import annotations

import json
import pathlib
import re
import sys
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DATA_DIR = REPO_ROOT / "data"

VALID_CATEGORIES = {"Town", "POI", "Building", "Water", "Forest", "Street"}
KEY_PATTERN = re.compile(r"^MapLabel_[A-Za-z0-9_]+$")
UI_KEY_PATTERN = re.compile(r"^UI_CML_[A-Za-z0-9_]+$")


def normalize_mod_id(mod_id: str) -> str:
    return re.sub(r"[^A-Za-z0-9]", "", mod_id).lower()


def normalize_source_text(text: str) -> str:
    collapsed = re.sub(r"<[Bb][Rr]\s*/?>", " ", text)
    collapsed = re.sub(r"\s+", " ", collapsed).strip()
    return collapsed.lower()


def load_json(name: str) -> Any:
    path = DATA_DIR / name
    if not path.exists():
        raise FileNotFoundError(f"Missing data file: {path}")
    return json.loads(path.read_text(encoding="utf-8"))


def resolve_template(name: str, templates: dict[str, Any], errors: list[str]) -> dict[str, Any]:
    visited: list[str] = []
    chain: list[dict[str, Any]] = []
    curr: str | None = name
    while curr is not None:
        if curr in visited:
            errors.append(f"templates.json: circular inheritance detected: {' -> '.join(visited + [curr])}")
            return {}
        if curr not in templates:
            errors.append(f"templates.json: template '{name}' inherits unknown parent '{curr}'")
            return {}
        visited.append(curr)
        tpl = templates[curr]
        chain.append(tpl)
        curr = tpl.get("inherits")
    merged: dict[str, Any] = {}
    for tpl in reversed(chain):
        merged.update(tpl)
    merged.pop("inherits", None)
    return merged


LABEL_STYLE_LIMITS = {
    "rotation": (-360, 360), "anchorX": (0, 1), "anchorY": (0, 1),
    "minZoom": (0, 24), "maxZoom": (0, 24),
    "r": (0, 1), "g": (0, 1), "b": (0, 1), "a": (0, 1),
}


def check_label_style(label: dict[str, Any], *, draft: bool = False) -> None:
    for field, (lo, hi) in LABEL_STYLE_LIMITS.items():
        if field in label:
            v = label[field]
            if type(v) not in (float, int) or not lo <= v <= hi:
                raise ValueError(f"invalid {field} {v!r}, expected {lo}..{hi}")
    if draft and ("minZoom" in label) != ("maxZoom" in label):
        raise ValueError("draft zoom limits must be supplied together")
    if label.get("minZoom", 0) > label.get("maxZoom", 24):
        raise ValueError("minZoom exceeds maxZoom")


def validate_label(
    label: dict[str, Any],
    context: str,
    templates: dict[str, Any],
    key_translations: dict[str, tuple[str, str, str]],
    errors: list[str],
) -> None:
    if not isinstance(label, dict):
        errors.append(f"{context}: label must be an object")
        return

    key = label.get("key")
    if not isinstance(key, str) or not KEY_PATTERN.match(key):
        errors.append(f"{context}: invalid label key {key!r} (must match ^MapLabel_[A-Za-z0-9_]+$)")

    for coord in ("x", "y"):
        val = label.get(coord)
        if not isinstance(val, (int, float)) or isinstance(val, bool):
            errors.append(f"{context} ({key}): '{coord}' must be a number")
        elif val < -100000 or val > 100000:
            errors.append(f"{context} ({key}): '{coord}'={val} is out of sane map bounds")

    tpl_type = label.get("type")
    if not isinstance(tpl_type, str) or tpl_type not in templates:
        errors.append(f"{context} ({key}): unknown template type {tpl_type!r}")

    if "scale" in label:
        sc = label["scale"]
        if not isinstance(sc, (int, float)) or isinstance(sc, bool) or sc <= 0 or sc > 50:
            errors.append(f"{context} ({key}): invalid scale {sc!r}")

    try:
        check_label_style(label)
    except ValueError as exc:
        errors.append(f"{context} ({key}): {exc}")

    text = label.get("text")
    if not isinstance(text, dict):
        errors.append(f"{context} ({key}): missing 'text' object with en/cn")
        return

    en = text.get("en")
    cn = text.get("cn")
    if not isinstance(en, str) or not en.strip():
        errors.append(f"{context} ({key}): missing or empty text.en")
    if not isinstance(cn, str) or not cn.strip():
        errors.append(f"{context} ({key}): missing or empty text.cn")

    if isinstance(key, str) and isinstance(en, str) and isinstance(cn, str):
        prev = key_translations.get(key)
        if prev is not None:
            prev_en, prev_cn, prev_ctx = prev
            if prev_en != en or prev_cn != cn:
                errors.append(
                    f"{context} ({key}): conflicting translation with {prev_ctx} "
                    f"(en: {prev_en!r} vs {en!r}, cn: {prev_cn!r} vs {cn!r})"
                )
        else:
            key_translations[key] = (en, cn, context)


def validate_all() -> tuple[list[str], dict[str, Any]]:
    errors: list[str] = []
    data: dict[str, Any] = {}

    for fname, dkey in (
        ("templates.json", "templates"),
        ("mods.json", "mods"),
        ("vanilla_extra.json", "vanilla_extra"),
        ("vanilla_sites.json", "vanilla_sites"),
        ("vanilla_rewrites.json", "vanilla_rewrites"),
        ("ui_strings.json", "ui_strings"),
        ("ui_strings_packs.json", "ui_strings_packs"),
    ):
        try:
            data[dkey] = load_json(fname)
        except Exception as exc:
            errors.append(f"Failed to load {fname}: {exc}")

    if errors:
        return errors, data

    templates = data["templates"]
    if not isinstance(templates, dict) or not templates:
        errors.append("templates.json: must be a non-empty object")
        return errors, data

    for tname, tpl in templates.items():
        if not isinstance(tpl, dict):
            errors.append(f"templates.json[{tname}]: must be an object")
            continue
        resolved = resolve_template(tname, templates, errors)
        if not resolved:
            continue
        cat = resolved.get("category")
        if cat not in VALID_CATEGORIES:
            errors.append(f"templates.json[{tname}]: invalid category {cat!r} (expected one of {sorted(VALID_CATEGORIES)})")
        for c in ("r", "g", "b", "a"):
            v = resolved.get(c)
            if not isinstance(v, (int, float)) or v < 0.0 or v > 1.0:
                errors.append(f"templates.json[{tname}]: invalid channel '{c}'={v!r}")
        if not isinstance(resolved.get("layerID"), str) or not resolved["layerID"]:
            errors.append(f"templates.json[{tname}]: missing layerID")
        min_z = resolved.get("minZoom")
        max_z = resolved.get("maxZoom")
        if not isinstance(min_z, (int, float)) or not isinstance(max_z, (int, float)) or min_z > max_z:
            errors.append(f"templates.json[{tname}]: invalid zoom range minZoom={min_z!r}, maxZoom={max_z!r}")

    key_translations: dict[str, tuple[str, str, str]] = {}

    # Validate mods.json
    mods = data["mods"]
    if not isinstance(mods, list):
        errors.append("mods.json: must be a list")
    else:
        seen_ids: set[str] = set()
        seen_mod_ids: dict[str, str] = {}
        seen_norm_mod_ids: dict[str, tuple[str, str]] = {}
        for idx, mod in enumerate(mods):
            ctx = f"mods.json[{idx}]"
            if not isinstance(mod, dict):
                errors.append(f"{ctx}: must be an object")
                continue
            mid = mod.get("id")
            if not isinstance(mid, str) or not mid.strip():
                errors.append(f"{ctx}: missing id")
            elif mid in seen_ids:
                errors.append(f"{ctx}: duplicate mod entry id '{mid}'")
            else:
                seen_ids.add(mid)
                ctx = f"mods.json[{mid}]"

            name = mod.get("name")
            if not isinstance(name, dict) or not name.get("en") or not name.get("cn"):
                errors.append(f"{ctx}: missing name.en or name.cn")

            ws = mod.get("workshopId")
            if ws is not None and not isinstance(ws, str):
                errors.append(f"{ctx}: workshopId must be a string")

            mod_ids = mod.get("modIds")
            if not isinstance(mod_ids, list) or not mod_ids:
                errors.append(f"{ctx}: modIds must be a non-empty list")
            else:
                for raw_id in mod_ids:
                    if not isinstance(raw_id, str) or not raw_id.strip():
                        errors.append(f"{ctx}: invalid modId {raw_id!r}")
                        continue
                    if raw_id.startswith("\\"):
                        errors.append(f"{ctx}: modId {raw_id!r} should not have a leading backslash")
                    if raw_id in seen_mod_ids:
                        errors.append(f"{ctx}: duplicate modId {raw_id!r} (already in {seen_mod_ids[raw_id]})")
                    else:
                        seen_mod_ids[raw_id] = ctx
                    norm = normalize_mod_id(raw_id)
                    if norm in seen_norm_mod_ids:
                        prev_raw, prev_ctx = seen_norm_mod_ids[norm]
                        errors.append(
                            f"{ctx}: normalized modId collision '{norm}' between {raw_id!r} and {prev_raw!r} ({prev_ctx})"
                        )
                    else:
                        seen_norm_mod_ids[norm] = (raw_id, ctx)

            labels = mod.get("labels")
            if not isinstance(labels, list) or (not labels and mod.get("allowEmptyLabels") is not True):
                errors.append(f"{ctx}: empty labels require an explicit allowEmptyLabels flag")
            elif labels and "allowEmptyLabels" in mod:
                errors.append(f"{ctx}: remove allowEmptyLabels when adding labels")
            else:
                for lidx, lbl in enumerate(labels):
                    validate_label(lbl, f"{ctx}.labels[{lidx}]", templates, key_translations, errors)

    # Validate vanilla_extra.json
    vanilla_extra = data["vanilla_extra"]
    if not isinstance(vanilla_extra, list):
        errors.append("vanilla_extra.json: must be a list")
    else:
        seen_groups: set[str] = set()
        for idx, grp in enumerate(vanilla_extra):
            ctx = f"vanilla_extra.json[{idx}]"
            if not isinstance(grp, dict):
                errors.append(f"{ctx}: must be an object")
                continue
            gid = grp.get("id")
            if not isinstance(gid, str) or not gid.strip():
                errors.append(f"{ctx}: missing group id")
            elif gid in seen_groups:
                errors.append(f"{ctx}: duplicate group id '{gid}'")
            else:
                seen_groups.add(gid)
                ctx = f"vanilla_extra.json[{gid}]"

            labels = grp.get("labels")
            if not isinstance(labels, list) or (not labels and grp.get("allowEmptyLabels") is not True):
                errors.append(f"{ctx}: empty labels require an explicit allowEmptyLabels flag")
            elif labels and "allowEmptyLabels" in grp:
                errors.append(f"{ctx}: remove allowEmptyLabels when adding labels")
            else:
                for lidx, lbl in enumerate(labels):
                    validate_label(lbl, f"{ctx}.labels[{lidx}]", templates, key_translations, errors)

    # Validate vanilla_rewrites.json
    rewrites = data["vanilla_rewrites"]
    if not isinstance(rewrites, list):
        errors.append("vanilla_rewrites.json: must be a list")
    else:
        seen_sources: dict[str, str] = {}
        seen_rw_keys: set[str] = set()
        for idx, rw in enumerate(rewrites):
            ctx = f"vanilla_rewrites.json[{idx}]"
            if not isinstance(rw, dict):
                errors.append(f"{ctx}: must be an object")
                continue
            key = rw.get("key")
            if not isinstance(key, str) or not KEY_PATTERN.match(key):
                errors.append(f"{ctx}: invalid rewrite key {key!r}")
                continue
            if key in seen_rw_keys:
                errors.append(f"{ctx}: duplicate rewrite key '{key}'")
            seen_rw_keys.add(key)

            sources = rw.get("sources")
            if not isinstance(sources, list) or not sources:
                errors.append(f"{ctx} ({key}): sources must be a non-empty list")
            else:
                for src in sources:
                    if not isinstance(src, str) or not src.strip():
                        errors.append(f"{ctx} ({key}): invalid source {src!r}")
                        continue
                    norm_src = normalize_source_text(src)
                    if norm_src in seen_sources and seen_sources[norm_src] != key:
                        errors.append(
                            f"{ctx} ({key}): normalized source {norm_src!r} collides with '{seen_sources[norm_src]}'"
                        )
                    seen_sources[norm_src] = key

            text = rw.get("text")
            if not isinstance(text, dict) or not text.get("en") or not text.get("cn"):
                errors.append(f"{ctx} ({key}): missing text.en or text.cn")
            else:
                en, cn = text["en"], text["cn"]
                prev = key_translations.get(key)
                if prev is not None and (prev[0] != en or prev[1] != cn):
                    errors.append(f"{ctx} ({key}): conflicting translation with {prev[2]}")
                else:
                    key_translations[key] = (en, cn, ctx)

    # Native annotations can repeat the same source key at different coordinates.
    native = data["vanilla_sites"]
    if not isinstance(native, dict) or any(not isinstance(native.get(k), dict) for k in ("sites", "names", "overrides")):
        errors.append("vanilla_sites.json: expected sites, names and overrides objects")
    else:
        for key, pair in native["names"].items():
            if not KEY_PATTERN.fullmatch(key) or not isinstance(pair, dict) or not all(
                isinstance(pair.get(lang), str) and pair[lang].strip() for lang in ("cn", "en")
            ):
                errors.append(f"Invalid native translation {key!r}")
        for sid, site in native["sites"].items():
            if not re.fullmatch(r"[0-9]+_[0-9]+", sid) or not isinstance(site, dict) or not (
                isinstance(site.get("sourceKey"), str)
                and (site["sourceKey"] in native["names"] or site["sourceKey"] in key_translations)
                and re.fullmatch(r"text-[a-z-]+", str(site.get("layerID", "")))
            ):
                errors.append(f"Invalid native site {sid!r}")
        for sid, label in native["overrides"].items():
            if sid not in native["sites"] or not isinstance(label, dict) or label.get("key") != f"MapLabel_CML_Vanilla_{sid}":
                errors.append(f"Invalid native override {sid!r}")
                continue
            validate_label(label, f"vanilla_sites.json[{sid}]", templates, key_translations, errors)

    # Validate ui_strings.json (core) and ui_strings_packs.json (expansion)
    seen_ui_keys: dict[str, str] = {}
    for fname, dkey in (
        ("ui_strings.json", "ui_strings"),
        ("ui_strings_packs.json", "ui_strings_packs"),
    ):
        ui_map = data[dkey]
        if not isinstance(ui_map, dict) or not ui_map:
            errors.append(f"{fname}: must be a non-empty object")
        else:
            for k, v in ui_map.items():
                if not UI_KEY_PATTERN.match(k):
                    errors.append(f"{fname}: key {k!r} must match ^UI_CML_[A-Za-z0-9_]+$")
                if k in seen_ui_keys:
                    errors.append(f"{fname}: duplicate UI key {k!r} already defined in {seen_ui_keys[k]}")
                else:
                    seen_ui_keys[k] = fname
                if (
                    not isinstance(v, dict)
                    or not isinstance(v.get("en"), str)
                    or not v["en"].strip()
                    or not isinstance(v.get("cn"), str)
                    or not v["cn"].strip()
                ):
                    errors.append(f"{fname}[{k}]: missing or empty en/cn translation")
                    continue
                for language in ("en", "cn"):
                    # B42 sends even plain labels through Formatter. A literal
                    # percent before a closing bracket or at end of text logs
                    # UnknownFormatConversionException on every UI refresh.
                    if re.search(r"%(?=$|[\s)）\]])", v[language].replace("%%", "")):
                        errors.append(f"{fname}[{k}].{language}: unescaped percent in UI text")

    return errors, data


def main() -> int:
    errors, data = validate_all()
    if errors:
        print(f"Validation FAILED with {len(errors)} error(s):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    mod_count = len(data["mods"])
    mod_id_count = sum(len(m["modIds"]) for m in data["mods"])
    mod_label_count = sum(len(m["labels"]) for m in data["mods"])
    van_label_count = sum(len(g["labels"]) for g in data["vanilla_extra"])
    rw_count = len(data["vanilla_rewrites"])
    ui_core_count = len(data["ui_strings"])
    ui_packs_count = len(data["ui_strings_packs"])
    print(
        f"Validation PASSED: {len(data['templates'])} templates, {mod_count} mods ({mod_id_count} modIds, "
        f"{mod_label_count} labels), {van_label_count} vanilla extra labels, {rw_count} vanilla rewrites, "
        f"{ui_core_count} core UI strings, {ui_packs_count} packs UI strings."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
