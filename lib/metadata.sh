#!/usr/bin/env bash
# Shared metadata and service discovery helpers.

metadata_discover() {
    local service="$1"
    local server_dir="$2"
    python3 - "$service" "$server_dir" <<'PY'
import glob, json, re, sys
from datetime import datetime, timezone
from pathlib import Path

service, directory = sys.argv[1], Path(sys.argv[2])
path = directory / "server.json"
properties = directory / "server.properties"
software_marker = directory / ".server-software"
terraria_config = directory / "serverconfig.txt"

try:
    existing = json.loads(path.read_text())
    if not isinstance(existing, dict):
        existing = {}
except (FileNotFoundError, json.JSONDecodeError, OSError):
    existing = {}

text = properties.read_text(errors="replace") if properties.exists() else ""
def prop(name, default=""):
    match = re.search(rf"(?m)^{re.escape(name)}=(.*)$", text)
    return match.group(1).strip() if match else default

def integer_prop(name, default):
    value = prop(name, str(default))
    try:
        return int(value)
    except (TypeError, ValueError):
        return default

name = service.removeprefix("gameserver-")
if name.startswith("minecraft-"):
    software = existing.get("software", "")
    if not software and software_marker.exists():
        software = software_marker.read_text(errors="replace").strip().lower()
    if not software:
        service_parts = name.split("-", 2)
        if len(service_parts) >= 2 and service_parts[1] in {"vanilla", "paper", "purpur", "fabric", "forge", "bukkit", "spigot"}:
            software = service_parts[1]
    if not software:
        if (directory / "fabric-server-launch.jar").exists(): software = "fabric"
        elif (directory / "run-forge.sh").exists(): software = "forge"
        elif glob.glob(str(directory / "paper*.jar")): software = "paper"
        elif glob.glob(str(directory / "purpur*.jar")): software = "purpur"
        elif glob.glob(str(directory / "bukkit*.jar")): software = "bukkit"
        elif glob.glob(str(directory / "spigot*.jar")): software = "spigot"
        elif (directory / "server.jar").exists(): software = "vanilla"
    if software not in {"vanilla", "paper", "purpur", "fabric", "forge", "bukkit", "spigot"}:
        software = "unknown"
    if software != "unknown":
        software_marker.write_text(software + "\n")
    data = {
        "game": "minecraft",
        "software": software,
        "requested_version": existing.get("requested_version") or prop("minecraft-version", "unknown"),
        "installed_version": existing.get("installed_version") or prop("minecraft-version", "unknown"),
        "server_port": integer_prop("server-port", 25565),
        "rcon_port": integer_prop("rcon.port", 25575),
        "rcon_password": prop("rcon.password", "rcon"),
        "difficulty": prop("difficulty", "normal"),
        "rcon_enabled": prop("enable-rcon", "false").lower() == "true",
        "service": service,
        "working_directory": str(directory),
    }
elif name.startswith("terraria-"):
    data = {"game":"terraria", "software":"terraria", "app_id":"105600", "update_method":"steamcmd", "service":service, "working_directory":str(directory)}
elif name.startswith("tmodloader-"):
    data = {"game":"tmodloader", "software":"tmodloader", "app_id":"1281930", "update_method":"steamcmd", "service":service, "working_directory":str(directory)}
else:
    data = {"game":"unknown", "software":"unknown", "service":service, "working_directory":str(directory)}

merged = existing | data
merged["discovered_at"] = datetime.now(timezone.utc).isoformat()
path.write_text(json.dumps(merged, indent=2, sort_keys=True) + "\n")
PY
}
