#!/usr/bin/env python3
"""Validate a DataCenter Tycoon 1.0.3 official mod folder.

Usage:
    python3 tools/validate_official_mod.py official/BladeBots/Mod
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ALLOWED_TOP_LEVEL = {
    "id", "name", "version", "author", "description", "descriptions",
    "game_version", "gameplay", "multiplayer", "requires", "load_after",
    "tags", "scripts", "settings", "content", "workshop_id",
}
ALLOWED_TAGS = {
    "Tweaks", "Content", "Machines", "Decor", "Cosmetics", "Systems",
    "Layouts", "Translation", "QoL",
}
ALLOWED_FILES = {
    ".json", ".txt", ".md", ".png", ".jpg", ".jpeg", ".bmp", ".uplugin",
    ".pak", ".utoc", ".ucas", ".wav", ".ogg",
}
ALLOWED_DIRS = {
    "tweaks", "parts", "items", "outfits", "buildables", "lang", "layouts",
    "images", "Paks",
}
IGNORED_NAMES = {"Thumbs.db", "desktop.ini", ".DS_Store"}
RESERVED_IDS = {"game", "engine", "script"}
RESERVED_DEVICE_NAMES = {
    "CON", "PRN", "AUX", "NUL",
    *(f"COM{i}" for i in range(1, 10)),
    *(f"LPT{i}" for i in range(1, 10)),
}
SETTING_TYPES = {"number", "bool", "choice", "string"}


def is_text_mapping(value) -> bool:
    return isinstance(value, dict) and all(
        isinstance(k, str) and isinstance(v, str) for k, v in value.items()
    )


def validate(mod_dir: Path) -> list[str]:
    errors: list[str] = []

    def err(msg: str) -> None:
        errors.append(msg)

    if not mod_dir.is_dir():
        return [f"not a directory: {mod_dir}"]

    mod_file = mod_dir / "mod.json"
    if not mod_file.is_file():
        return [f"missing {mod_file}"]

    try:
        mod = json.loads(mod_file.read_text(encoding="utf-8"))
    except Exception as exc:
        return [f"mod.json is not valid JSON: {exc}"]

    if not isinstance(mod, dict):
        return ["mod.json root must be an object"]

    unknown = sorted(set(mod) - ALLOWED_TOP_LEVEL)
    for key in unknown:
        err(f"mod.json: unknown top-level field '{key}'")

    mod_id = mod.get("id")
    if not isinstance(mod_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", mod_id):
        err("mod.json: id must be 1..64 chars of letters, digits, '_' or '-'")
    elif mod_id.lower() in RESERVED_IDS or mod_id.upper() in RESERVED_DEVICE_NAMES:
        err(f"mod.json: id '{mod_id}' is reserved")

    for key, max_len in (("name", 128), ("author", 64), ("description", 8000)):
        value = mod.get(key)
        if not isinstance(value, str) or not value.strip():
            err(f"mod.json: {key} must be a non-empty string")
        elif len(value) > max_len:
            err(f"mod.json: {key} exceeds {max_len} characters")

    if not isinstance(mod.get("version"), str) or not mod["version"].strip():
        err("mod.json: version must be a non-empty string")
    if mod.get("game_version") != "1.0.3":
        err("mod.json: game_version must be '1.0.3' for this package")

    if not isinstance(mod.get("gameplay"), bool):
        err("mod.json: gameplay must be a boolean")

    multiplayer = mod.get("multiplayer")
    if multiplayer not in (None, "host_only", "any", "all"):
        err("mod.json: multiplayer must be host_only, any or all")
    if mod.get("scripts") or mod.get("content") or (mod_dir / "Paks").is_dir():
        if multiplayer != "all":
            err("mod.json: mods with scripts/content/Paks must declare multiplayer 'all'")

    descriptions = mod.get("descriptions")
    if descriptions is not None:
        if not is_text_mapping(descriptions):
            err("mod.json: descriptions must map language codes to strings")
        for lang in descriptions:
            if not re.fullmatch(r"[A-Za-z]{2,3}(?:-[A-Za-z0-9]+)*", lang):
                err(f"mod.json: suspicious language code '{lang}' in descriptions")

    tags = mod.get("tags", [])
    if not isinstance(tags, list) or not all(isinstance(t, str) for t in tags):
        err("mod.json: tags must be an array of strings")
    else:
        if len(tags) > 64:
            err("mod.json: too many tags")
        for tag in tags:
            if tag not in ALLOWED_TAGS:
                err(f"mod.json: unknown tag '{tag}'")

    settings = mod.get("settings", [])
    if not isinstance(settings, list):
        err("mod.json: settings must be an array")
    else:
        if len(settings) > 64:
            err("mod.json: more than 64 settings")
        seen_keys: set[str] = set()
        for i, setting in enumerate(settings):
            where = f"mod.json settings[{i}]"
            if not isinstance(setting, dict):
                err(f"{where}: must be an object")
                continue
            key = setting.get("key")
            if not isinstance(key, str) or not key:
                err(f"{where}: missing key")
            elif key in seen_keys:
                err(f"{where}: duplicate key '{key}'")
            else:
                seen_keys.add(key)
            stype = setting.get("type")
            if stype not in SETTING_TYPES:
                err(f"{where}: invalid type {stype!r}")
            if "default" not in setting:
                err(f"{where}: missing default")
            if stype == "bool" and not isinstance(setting.get("default"), bool):
                err(f"{where}: bool default must be true/false")
            if stype == "number":
                default = setting.get("default")
                if not isinstance(default, (int, float)) or isinstance(default, bool):
                    err(f"{where}: number default must be numeric")
                else:
                    if "min" in setting and default < setting["min"]:
                        err(f"{where}: default below min")
                    if "max" in setting and default > setting["max"]:
                        err(f"{where}: default above max")
            if stype == "choice":
                options = setting.get("options")
                if not isinstance(options, list) or not options:
                    err(f"{where}: choice options must be a non-empty array")
                elif not all(isinstance(o, str) for o in options):
                    err(f"{where}: choice options must be strings in the official format")
                elif setting.get("default") not in options:
                    err(f"{where}: choice default is not in options")
            label = setting.get("label")
            if not isinstance(label, (str, dict)):
                err(f"{where}: label must be a string or localized object")
            elif isinstance(label, dict) and not is_text_mapping(label):
                err(f"{where}: localized label must map languages to strings")
            help_value = setting.get("help")
            if help_value is not None and not isinstance(help_value, (str, dict)):
                err(f"{where}: help must be a string or localized object")

        if mod_id == "BladeBots":
            enabled = next((s for s in settings if s.get("key") == "enabled"), None)
            if not enabled:
                err("BladeBots: missing 'enabled' setting")
            elif enabled.get("default") is not False:
                err("BladeBots: 'enabled' must default to false")

    if mod.get("min_modkit") is not None:
        err("mod.json: 'min_modkit' is not an official field")

    # Package files.
    for path in sorted(mod_dir.rglob("*")):
        rel = path.relative_to(mod_dir)
        if path.name in IGNORED_NAMES:
            continue
        if path.is_dir():
            if rel.parts[0] not in ALLOWED_DIRS and rel.parts[0] != "__pycache__":
                # Only known data folders belong in the Mod/ folder.
                err(f"unexpected directory in mod package: {rel}")
            continue
        ext = path.suffix.lower()
        if ext == ".lua":
            err(f"forbidden Lua file in official mod package: {rel}")
        elif ext not in ALLOWED_FILES:
            err(f"file extension not allowed by the Workshop: {rel}")
        if len(rel.parts) == 1 and path.name == "config.json":
            err("official package must not contain legacy config.json")

    lang_dir = mod_dir / "lang"
    if mod_id == "BladeBots":
        for lang in ("en", "es"):
            lang_file = lang_dir / f"{lang}.json"
            if not lang_file.is_file():
                err(f"missing language file: lang/{lang}.json")
                continue
            try:
                data = json.loads(lang_file.read_text(encoding="utf-8"))
            except Exception as exc:
                err(f"lang/{lang}.json is not valid JSON: {exc}")
                continue
            if not is_text_mapping(data):
                err(f"lang/{lang}.json must map keys to strings")

    return errors


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    mod_dir = Path(argv[1])
    errors = validate(mod_dir)
    if errors:
        print(f"INVALID: {mod_dir}")
        for item in errors:
            print(f"  - {item}")
        return 1
    print(f"OK: {mod_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
