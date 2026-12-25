#!/usr/bin/env bash
# Interactive manager for all gameserver-*.service units.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

command -v systemctl >/dev/null 2>&1 || {
    echo "systemctl is required."
    exit 1
}

mapfile -t SERVICES < <(
    systemctl list-unit-files --type=service --no-legend 'gameserver-*.service' |
    awk '{print $1}' |
    sort
)

if (( ${#SERVICES[@]} == 0 )); then
    echo "No game-server services found."
    exit 0
fi

while true; do
    printf '\n=== Game Server Manager ===\n'
    for i in "${!SERVICES[@]}"; do
        service="${SERVICES[$i]}"
        state="$(systemctl is-active "$service" 2>/dev/null || true)"
        enabled="$(systemctl is-enabled "$service" 2>/dev/null || true)"
        [[ "$state" == "active" ]] && state="RUNNING" || state="STOPPED"
        [[ "$enabled" == "enabled" ]] && enabled="boot:yes" || enabled="boot:no"
        printf '%2d) %-48s [%s, %s]\n' "$((i + 1))" "$service" "$state" "$enabled"
    done
    printf ' q) Quit\n'

    read -rp $'\nSelect a server: ' choice
    [[ "$choice" == "q" || "$choice" == "Q" ]] && exit 0
    [[ "$choice" =~ ^[0-9]+$ ]] || { echo "Enter a listed number or q."; continue; }
    (( choice >= 1 && choice <= ${#SERVICES[@]} )) || { echo "Selection out of range."; continue; }

    service="${SERVICES[$((choice - 1))]}"
    printf '\nSelected: %s\n' "$service"
    echo "1) Start"
    echo "2) Stop"
    echo "3) Restart"
    echo "4) Status"
    echo "5) Live logs"
    echo "6) Enable on boot"
    echo "7) Disable on boot"
    echo "8) Open mcrcon"
    echo "9) Check/update server software"
    echo "10) Show saved server info"
    echo "11) Discover/regenerate server metadata"
    echo "12) Back"
    read -rp "Action [1-12]: " action

    case "$action" in
        1) sudo systemctl start "$service" ;;
        2) sudo systemctl stop "$service" ;;
        3) sudo systemctl restart "$service" ;;
        4) sudo systemctl status "$service" --no-pager ;;
        5) sudo journalctl -u "$service" -f ;;
        6) sudo systemctl enable "$service" ;;
        7) sudo systemctl disable "$service" ;;
        8)
            if [[ "$service" != gameserver-minecraft-* ]]; then
                echo "mcrcon is available only for Minecraft servers."
                continue
            fi
            command -v mcrcon >/dev/null 2>&1 || { echo "mcrcon is not installed or not in PATH."; continue; }
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            [[ -n "$server_dir" && -f "$server_dir/server.properties" ]] || { echo "Could not locate this server's server.properties."; continue; }
            rcon_port="$(sed -n 's/^rcon\.port=//p' "$server_dir/server.properties" | tail -n1)"
            rcon_password="$(sed -n 's/^rcon\.password=//p' "$server_dir/server.properties" | tail -n1)"
            rcon_enabled="$(sed -n 's/^enable-rcon=//p' "$server_dir/server.properties" | tail -n1)"
            if [[ "$rcon_enabled" != "true" || -z "$rcon_port" || -z "$rcon_password" ]]; then
                echo "RCON is not configured for this server."
                continue
            fi
            printf '\nOpening mcrcon for %s...\n' "$service"
            mcrcon -H 127.0.0.1 -P "$rcon_port" -p "$rcon_password"
            ;;
        9)
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            if [[ -n "$server_dir" && ! -f "$server_dir/server.json" ]]; then
                echo "Metadata missing; discovering server information automatically..."
                python3 - "$service" "$server_dir" <<'PY'
import glob, json, re, sys
from pathlib import Path
service, directory = sys.argv[1], Path(sys.argv[2])
path, properties = directory / "server.json", directory / "server.properties"
text = properties.read_text(errors="replace") if properties.exists() else ""
try:
    existing = json.loads(path.read_text())
except (FileNotFoundError, json.JSONDecodeError):
    existing = {}
def prop(name, default=""):
    match = re.search(rf"(?m)^{re.escape(name)}=(.*)$", text)
    return match.group(1).strip() if match else default
name = service.removeprefix("gameserver-")
if name.startswith("minecraft-"):
    software = "unknown"
    if (directory / "fabric-server-launch.jar").exists(): software = "fabric"
    elif (directory / "run-forge.sh").exists(): software = "forge"
    elif glob.glob(str(directory / "purpur*.jar")): software = "purpur"
    elif glob.glob(str(directory / "paper*.jar")): software = "paper"
    elif glob.glob(str(directory / "server.jar")).exists(): software = "vanilla"
    data={
        "game":"minecraft",
        "software":software,
        "requested_version":existing.get("requested_version", "latest"),
        "installed_version":existing.get("installed_version", "unknown"),
        "server_port":int(prop("server-port","25565") or 25565),
        "rcon_port":int(prop("rcon.port","25575") or 25575),
        "rcon_password":prop("rcon.password","rcon"),
        "difficulty":prop("difficulty","normal"),
        "service":service,
        "working_directory":str(directory)
    }
elif name.startswith("terraria-"):
    data={"game":"terraria","software":"terraria","app_id":"105600","service":service,"working_directory":str(directory)}
elif name.startswith("tmodloader-"):
    data={"game":"tmodloader","software":"tmodloader","app_id":"1281930","service":service,"working_directory":str(directory)}
else:
    data={"game":"unknown","software":"unknown","service":service,"working_directory":str(directory)}
merged = existing | data
path.write_text(json.dumps(merged, indent=2) + "\n")
PY
            fi
            [[ -n "$server_dir" && -f "$server_dir/server.json" ]] || { echo "No saved server metadata found."; continue; }

            game="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("game",""))' "$server_dir/server.json")"
            software="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("software",""))' "$server_dir/server.json")"

            if [[ "$game" == "minecraft" ]]; then
                export SERVER_DIR="$server_dir" MC_TYPE="$software"
                read -rp "Minecraft version [latest]: " mc_version
                mc_version="${mc_version:-latest}"

                if [[ "$mc_version" == "latest" ]]; then
                    resolved="$(python3 - "$server_dir" "$software" "$mc_version" <<'PY'
import json, pathlib, sys, urllib.request
directory, kind, requested = sys.argv[1], sys.argv[2], sys.argv[3]
url = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
req = urllib.request.Request(url, headers={"User-Agent": "HomeGameServerSetup/1.0"})
with urllib.request.urlopen(req, timeout=30) as response:
    manifest = json.load(response)
print(manifest["latest"]["release"])
PY
)"
                else
                    resolved="$mc_version"
                fi

                saved="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("installed_version", d.get("requested_version","latest")))' "$server_dir/server.json")"
                printf 'Saved: %s | Latest/requested: %s\n' "$saved" "$resolved"
                read -rp "Download and update? [y/N]: " confirm
                [[ "${confirm,,}" == "y" ]] || continue

                was_active=false
                [[ "$(systemctl is-active "$service" 2>/dev/null || true)" == "active" ]] && was_active=true
                [[ "$was_active" == true ]] && sudo systemctl stop "$service"

                backup_dir="$server_dir/backups/update-$(date +%Y%m%d-%H%M%S)"
                mkdir -p "$backup_dir"
                tar -czf "$backup_dir/files-before-update.tgz" -C "$server_dir" --exclude=backups --exclude=world* --exclude="*.log" --exclude=logs .

                # Install into a staging directory so a failed download cannot partially
                # overwrite the live server.  The install script writes launcher files
                # and an EULA file according to the selected Minecraft implementation.
                stage_dir="$(mktemp -d)"
                cp -a "$server_dir/eula.txt" "$stage_dir/eula.txt" 2>/dev/null || true
                export SERVER_DIR="$stage_dir" MC_TYPE="$software" MC_VERSION="$resolved"
                if bash "$SCRIPT_DIR/games/minecraft/install.sh"; then
                    if [[ "$software" == "vanilla" || "$software" == "paper" || "$software" == "purpur" ]]; then
                        install -m 0644 "$stage_dir/server.jar" "$server_dir/server.jar"
                    elif [[ "$software" == "fabric" ]]; then
                        install -m 0644 "$stage_dir/fabric-server-launch.jar" "$server_dir/fabric-server-launch.jar"
                    elif [[ "$software" == "forge" ]]; then
                        [[ -f "$stage_dir/run-forge.sh" ]] || { rm -rf "$stage_dir"; echo "Forge update did not produce run-forge.sh."; [[ "$was_active" == true ]] && sudo systemctl start "$service"; continue; }
                        cp -a "$stage_dir/run-forge.sh" "$server_dir/run-forge.sh"
                        cp -a "$stage_dir/libraries" "$server_dir/" 2>/dev/null || true
                        cp -a "$stage_dir/forge-"*.jar "$server_dir/" 2>/dev/null || true
                    else
                        rm -rf "$stage_dir"
                        echo "Unsupported Minecraft software type: $software"
                        [[ "$was_active" == true ]] && sudo systemctl start "$service"
                        continue
                    fi

                    python3 - "$server_dir/server.json" "$mc_version" "$resolved" "$service" "$server_dir" <<'PY'
import json, pathlib, sys
from datetime import datetime, timezone
path = pathlib.Path(sys.argv[1])
data = json.loads(path.read_text())
data["requested_version"] = sys.argv[2]
data["installed_version"] = sys.argv[3]
data["service"] = sys.argv[4]
data["working_directory"] = sys.argv[5]
data["updated_at"] = datetime.now(timezone.utc).isoformat()
path.write_text(json.dumps(data, indent=2) + "\n")
PY
                    rm -rf "$stage_dir"
                    echo "Minecraft updated to $resolved. Backup: $backup_dir"
                    [[ "$was_active" == true ]] && sudo systemctl start "$service"
                else
                    rm -rf "$stage_dir"
                    echo "Minecraft update failed; live server files were not changed. Backup: $backup_dir"
                    [[ "$was_active" == true ]] && sudo systemctl start "$service"
                fi

            elif [[ "$game" == terraria || "$game" == tmodloader ]]; then
                app_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("app_id",""))' "$server_dir/server.json")"
                command -v steamcmd >/dev/null 2>&1 || { echo "steamcmd is not installed or not in PATH."; continue; }
                read -rp "Update $game with SteamCMD? [y/N]: " confirm
                [[ "${confirm,,}" == "y" ]] || continue
                was_active=false
                [[ "$(systemctl is-active "$service" 2>/dev/null || true)" == "active" ]] && was_active=true
                [[ "$was_active" == true ]] && sudo systemctl stop "$service"
                backup_dir="$server_dir/backups/update-$(date +%Y%m%d-%H%M%S)"
                mkdir -p "$backup_dir"
                tar -czf "$backup_dir/files-before-update.tgz" -C "$server_dir" --exclude=backups .
                if steamcmd +force_install_dir "$server_dir" +login anonymous +app_update "$app_id" validate +quit; then
                    python3 - "$server_dir/server.json" "$service" "$server_dir" <<'PY'
import json, pathlib, sys
from datetime import datetime, timezone
path = pathlib.Path(sys.argv[1])
data = json.loads(path.read_text())
data["service"] = sys.argv[2]
data["working_directory"] = sys.argv[3]
data["updated_at"] = datetime.now(timezone.utc).isoformat()
path.write_text(json.dumps(data, indent=2) + "\n")
PY
                    echo "SteamCMD update completed for $game. Backup: $backup_dir"
                else
                    echo "SteamCMD update failed for $game. Backup: $backup_dir"
                fi
                [[ "$was_active" == true ]] && sudo systemctl start "$service"
            else
                echo "Saved metadata does not identify a supported update type."
            fi
            ;;
        10)
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            if [[ -n "$server_dir" && -f "$server_dir/server.json" ]]; then
                python3 -m json.tool "$server_dir/server.json"
            else
                echo "No saved server metadata found. Choose action 11 to discover it."
            fi
            ;;
        11)
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            if [[ -z "$server_dir" || ! -d "$server_dir" ]]; then
                echo "Could not locate this server's working directory."
                continue
            fi

            python3 - "$service" "$server_dir" <<'PY'
import glob, json, re, sys
from pathlib import Path

service, directory = sys.argv[1], Path(sys.argv[2])
path = directory / "server.json"
properties = directory / "server.properties"

try:
    existing = json.loads(path.read_text())
except (FileNotFoundError, json.JSONDecodeError):
    existing = {}

text = properties.read_text(errors="replace") if properties.exists() else ""
def prop(name, default=""):
    match = re.search(rf"(?m)^{re.escape(name)}=(.*)$", text)
    return match.group(1).strip() if match else default

name = service.removeprefix("gameserver-")
if name.startswith("minecraft-"):
    game, software = "minecraft", "vanilla"
    if (directory / "fabric-server-launch.jar").exists(): software = "fabric"
    elif glob.glob(str(directory / "paper*.jar")): software = "paper"
    elif glob.glob(str(directory / "purpur*.jar")): software = "purpur"
    elif glob.glob(str(directory / "bukkit*.jar")): software = "bukkit"
    elif glob.glob(str(directory / "spigot*.jar")): software = "spigot"
    elif glob.glob(str(directory / "forge*.jar")): software = "forge"
    elif glob.glob(str(directory / "server.jar")).exists(): software = "vanilla"
    data = {
        "game": game,
        "software": software,
        "requested_version": existing.get("requested_version", prop("minecraft-version", "unknown")),
        "installed_version": existing.get("installed_version", prop("minecraft-version", "unknown")),
        "server_port": int(prop("server-port", "25565") or 25565),
        "rcon_port": int(prop("rcon.port", "25575") or 25575),
        "rcon_password": prop("rcon.password", "rcon"),
        "difficulty": prop("difficulty", "normal"),
        "service": service,
        "working_directory": str(directory),
    }
elif name.startswith("terraria-"):
    data = {"game":"terraria", "software":"terraria", "app_id":"105600", "service":service, "working_directory":str(directory)}
elif name.startswith("tmodloader-"):
    data = {"game":"tmodloader", "software":"tmodloader", "app_id":"1281930", "service":service, "working_directory":str(directory)}
else:
    data = {"game":"unknown", "software":"unknown", "service":service, "working_directory":str(directory)}

path.write_text(json.dumps(data, indent=2) + "\n")
print(json.dumps(data, indent=2))
PY
            ;;
        12) continue ;;
        *) echo "Invalid action." ;;
    esac
done
