#!/usr/bin/env python3
"""Check and update manifest-managed Minecraft plugins."""
from __future__ import annotations

import argparse
import json
import shutil
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

USER_AGENT = "game-server-tools/1.0"


def request_json(url: str):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)


def download(url: str, destination: Path) -> None:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=60) as response, destination.open("wb") as output:
        shutil.copyfileobj(response, output)


def load_manifest(path: Path) -> list[dict]:
    try:
        data = json.loads(path.read_text())
    except (FileNotFoundError, json.JSONDecodeError) as exc:
        raise SystemExit(f"Could not read plugin manifest {path}: {exc}")
    if not isinstance(data, dict) or not isinstance(data.get("plugins"), list):
        raise SystemExit(f"Plugin manifest {path} must contain a plugins array.")
    result = []
    for item in data["plugins"]:
        if not isinstance(item, dict):
            raise SystemExit("Each plugin manifest entry must be an object.")
        for field in ("name", "provider", "project", "file"):
            if not isinstance(item.get(field), str) or not item[field].strip():
                raise SystemExit(f"Each plugin entry requires a non-empty {field}.")
        if item["provider"] not in {"modrinth", "hangar"}:
            raise SystemExit(f"Unsupported plugin provider: {item['provider']}")
        result.append(item)
    return result


def read_zip_text(archive: Path, member: str) -> str:
    import zipfile
    try:
        with zipfile.ZipFile(archive) as zipped:
            return zipped.read(member).decode("utf-8", errors="replace")
    except (KeyError, OSError, zipfile.BadZipFile):
        return ""


def discover_metadata(archive: Path) -> dict:
    import re
    import zipfile

    try:
        with zipfile.ZipFile(archive) as zipped:
            names = set(zipped.namelist())
            if "plugin.yml" in names:
                text = zipped.read("plugin.yml").decode("utf-8", errors="replace")
                values = {}
                for key in ("name", "version", "main", "description"):
                    match = re.search(rf"(?m)^{key}:\\s*['\"]?([^'\"#\\n]+)", text)
                    if match:
                        values[key] = match.group(1).strip()
                return {"type": "plugin", "format": "bukkit", **values}
            if "paper-plugin.yml" in names:
                text = zipped.read("paper-plugin.yml").decode("utf-8", errors="replace")
                values = {}
                for key in ("name", "version", "main", "description"):
                    match = re.search(rf"(?m)^{key}:\\s*['\"]?([^'\"#\\n]+)", text)
                    if match:
                        values[key] = match.group(1).strip()
                return {"type": "plugin", "format": "paper", **values}
            for member in ("fabric.mod.json",):
                if member in names:
                    data = json.loads(zipped.read(member).decode("utf-8", errors="replace"))
                    return {"type": "mod", "format": "fabric", "name": data.get("name", data.get("id", "")), "id": data.get("id", ""), "version": str(data.get("version", ""))}
            for member in ("META-INF/mods.toml", "META-INF/neoforge.mods.toml"):
                if member in names:
                    text = zipped.read(member).decode("utf-8", errors="replace")
                    mod_id = re.search(r'modId="([^"]+)"', text)
                    display = re.search(r'displayName="([^"]+)"', text)
                    version = re.search(r'version="([^"]+)"', text)
                    return {"type": "mod", "format": "forge", "name": display.group(1) if display else (mod_id.group(1) if mod_id else archive.stem), "id": mod_id.group(1) if mod_id else "", "version": version.group(1) if version else ""}
    except (OSError, zipfile.BadZipFile, json.JSONDecodeError):
        pass
    return {"type": "unknown", "name": archive.stem, "version": ""}


def discover_plugins(directory: Path) -> list[dict]:
    plugin_dir = directory / "plugins"
    files = sorted(plugin_dir.glob("*.jar")) if plugin_dir.is_dir() else []
    discovered = []
    for archive in files:
        metadata = discover_metadata(archive)
        name = metadata.get("name") or archive.stem
        discovered.append({"name": name, "provider": "manual", "project": "", "file": str(archive.relative_to(directory)), "installed_version": metadata.get("version", ""), "match_confidence": "none", "metadata": metadata})
    return discovered


def discover_manifest(directory: Path, output: Path) -> list[dict]:
    entries = discover_plugins(directory)
    output.write_text(json.dumps({"plugins": entries}, indent=2) + "\n")
    return entries
def modrinth_latest(item: dict, minecraft_version: str, software: str) -> tuple[str, str]:
    loaders = item.get("loaders") or ([software] if software in {"paper", "purpur", "fabric", "forge"} else [])
    query = {"game_versions": json.dumps([minecraft_version])}
    if loaders:
        query["loaders"] = json.dumps(loaders)
    url = "https://api.modrinth.com/v2/project/{}/version?{}".format(
        urllib.parse.quote(item["project"], safe="/"), urllib.parse.urlencode(query)
    )
    versions = request_json(url)
    if not versions:
        raise SystemExit(f"No compatible Modrinth release found for {item['name']}.")
    version = versions[0]
    files = [file for file in version.get("files", []) if file.get("primary")]
    files = files or version.get("files", [])
    if not files or not files[0].get("url"):
        raise SystemExit(f"Modrinth release {version.get('version_number', '?')} has no downloadable file for {item['name']}.")
    return version.get("version_number", version.get("id", "unknown")), files[0]["url"]


def hangar_latest(item: dict, minecraft_version: str, software: str) -> tuple[str, str]:
    project = item["project"].strip("/")
    url = f"https://hangar.papermc.io/api/v1/projects/{project}/versions?limit=25&platform={urllib.parse.quote(software.upper())}"
    data = request_json(url)
    versions = data.get("result", []) if isinstance(data, dict) else []
    for version in versions:
        dependencies = version.get("platformDependencies", {})
        supported = dependencies.get(software.upper(), [])
        if not supported or minecraft_version in supported or any(minecraft_version in value for value in supported):
            number = version.get("name") or version.get("version", "unknown")
            download_url = f"https://hangar.papermc.io/api/v1/projects/{project}/versions/{urllib.parse.quote(number)}/{software.upper()}/download"
            return number, download_url
    raise SystemExit(f"No compatible Hangar release found for {item['name']}.")


def latest(item: dict, minecraft_version: str, software: str) -> tuple[str, str]:
    if item["provider"] == "modrinth":
        return modrinth_latest(item, minecraft_version, software)
    return hangar_latest(item, minecraft_version, software)


def inspect_plugins(directory: Path, manifest: Path, minecraft_version: str, software: str) -> list[dict]:
    updates = []
    for item in load_manifest(manifest):
        target = directory / item["file"]
        installed = item.get("installed_version", "unknown")
        available, url = latest(item, minecraft_version, software)
        if installed != available:
            updates.append({"item": item, "target": target, "installed": installed, "available": available, "url": url})
    return updates


def create_update_plan(directory: Path, manifest: Path, minecraft_version: str, software: str, output: Path) -> dict:
    updates = inspect_plugins(directory, manifest, minecraft_version, software)
    plan = {
        "minecraft_version": minecraft_version,
        "software": software,
        "manifest": str(manifest),
        "updates": [
            {
                "name": update["item"]["name"],
                "file": str(update["target"].relative_to(directory)),
                "installed": update["installed"],
                "available": update["available"],
                "url": update["url"],
            }
            for update in updates
        ],
    }
    output.write_text(json.dumps(plan, indent=2) + "\n")
    return plan


def validate_update_plan(directory: Path, manifest: Path, plan_path: Path, minecraft_version: str, software: str) -> tuple[dict, dict[str, dict]]:
    try:
        plan = json.loads(plan_path.read_text())
        if plan.get("manifest") != str(manifest) or not isinstance(plan.get("updates"), list):
            raise ValueError("draft does not match this plugin manifest")
        if plan.get("minecraft_version") != minecraft_version or plan.get("software") != software:
            raise ValueError("draft was generated for a different Minecraft version or server software")
    except (OSError, json.JSONDecodeError, ValueError, AttributeError) as exc:
        raise SystemExit(f"Could not read plugin update draft {plan_path}: {exc}")
    items = {item["name"]: item for item in load_manifest(manifest)}
    for update in plan["updates"]:
        name, relative = update.get("name"), update.get("file")
        item = items.get(name)
        if not item or item.get("file") != relative or item.get("installed_version", "unknown") != update.get("installed"):
            raise SystemExit(f"Plugin manifest changed since the draft was created: {name}")
        url = update.get("url", "")
        if not isinstance(url, str) or urllib.parse.urlparse(url).scheme != "https":
            raise SystemExit(f"Unsafe download URL in plugin update draft: {name}")
        target = (directory / relative).resolve()
        if directory.resolve() not in target.parents:
            raise SystemExit(f"Plugin target escapes server directory: {name}")
    return plan, items


def apply_update_plan(directory: Path, manifest: Path, plan_path: Path, minecraft_version: str, software: str) -> list[dict]:
    plan, items = validate_update_plan(directory, manifest, plan_path, minecraft_version, software)
    for update in plan["updates"]:
        target = (directory / update["file"]).resolve()
        item = items[update["name"]]
        target.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=target.parent, suffix=".download", delete=False) as temporary:
            temporary_path = Path(temporary.name)
        try:
            download(update["url"], temporary_path)
            temporary_path.replace(target)
        finally:
            temporary_path.unlink(missing_ok=True)
        item["installed_version"] = update["available"]
    manifest.write_text(json.dumps({"plugins": list(items.values())}, indent=2) + "\n")
    return plan["updates"]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("check", "update", "discover", "draft", "apply"))
    parser.add_argument("directory", type=Path)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("minecraft_version")
    parser.add_argument("software")
    parser.add_argument("output", type=Path, nargs="?")
    args = parser.parse_args()
    if args.command == "discover":
        entries = discover_manifest(args.directory, args.manifest)
        print(json.dumps(entries))
        return 0
    if args.command == "draft":
        if args.output is None:
            raise SystemExit("draft command requires an output path")
        plan = create_update_plan(args.directory, args.manifest, args.minecraft_version, args.software, args.output)
        print(json.dumps(plan))
        return 0
    if args.command == "apply":
        if args.output is None:
            raise SystemExit("apply command requires a draft path")
        print(json.dumps(apply_update_plan(args.directory, args.manifest, args.output, args.minecraft_version, args.software)))
        return 0
    updates = inspect_plugins(args.directory, args.manifest, args.minecraft_version, args.software)
    if args.command == "check":
        print(json.dumps([
            {
                "name": update["item"]["name"],
                "installed": update["installed"],
                "available": update["available"],
                "url": update["url"],
            }
            for update in updates
        ]))
        return 0
    for update in updates:
        target = update["target"]
        target.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=target.parent, suffix=".download", delete=False) as temporary:
            temporary_path = Path(temporary.name)
        try:
            download(update["url"], temporary_path)
            temporary_path.replace(target)
        finally:
            temporary_path.unlink(missing_ok=True)
        update["item"]["installed_version"] = update["available"]
    manifest_items = load_manifest(args.manifest)
    by_name = {item["name"]: item for item in manifest_items}
    for update in updates:
        by_name[update["item"]["name"]]["installed_version"] = update["available"]
    args.manifest.write_text(json.dumps({"plugins": list(by_name.values())}, indent=2) + "\n")
    print(json.dumps([{"name": update["item"]["name"], "version": update["available"]} for update in updates]))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except urllib.error.HTTPError as exc:
        raise SystemExit(f"Plugin provider returned HTTP {exc.code}: {exc.reason}")
    except urllib.error.URLError as exc:
        raise SystemExit(f"Could not reach plugin provider: {exc.reason}")
