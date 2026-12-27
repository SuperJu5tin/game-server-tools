#!/usr/bin/env bash
# Interactive manager for all gameserver-*.service units.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"
source "$SCRIPT_DIR/lib/metadata.sh"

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

plugin_update_flow() {
    local server_dir="$1" service="$2" software="$3"
    local manifest="$server_dir/plugins.json" discovery="$server_dir/plugins.discovery.json"
    local minecraft_version draft_output draft_json

    if [[ ! -f "$server_dir/server.json" ]]; then
        metadata_discover "$service" "$server_dir"
    fi
    if [[ ! -f "$manifest" ]]; then
        if python3 "$SCRIPT_DIR/lib/plugin-manager.py" discover "$server_dir" "$discovery" "" "$software" >/dev/null; then
            echo "No plugins.json manifest exists. Discovered plugin inventory draft: $discovery"
            python3 -m json.tool "$discovery"
            echo "Review the draft, fill in provider/project values for plugins to manage, then save it as $manifest."
        else
            echo "Plugin discovery failed."
        fi
        return 0
    fi

    minecraft_version="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("installed_version", ""))' "$server_dir/server.json")"
    [[ "$minecraft_version" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || { echo "Installed Minecraft version is unknown; metadata discovery could not determine it."; return 1; }
    draft_output="$server_dir/plugins.update-draft.json"
    if ! draft_json="$(python3 "$SCRIPT_DIR/lib/plugin-manager.py" draft "$server_dir" "$manifest" "$minecraft_version" "$software" "$draft_output")"; then
        echo "$draft_json"
        return 1
    fi
    echo "Plugin update draft (Minecraft $minecraft_version, $software): $draft_output"
    python3 - "$draft_output" <<'PY'
import json, sys
plan = json.load(open(sys.argv[1]))
if not plan["updates"]:
    print("  No compatible plugin updates found.")
for plugin in plan["updates"]:
    print(f"  {plugin['name']}: {plugin['installed']} -> {plugin['available']} ({plugin['file']})")
PY
    if [[ "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["updates"]))' "$draft_output")" == 0 ]]; then
        return 0
    fi
    read -rp "Apply the reviewed plugin update draft? [y/N]: " confirm
    [[ "${confirm,,}" == "y" ]] || { echo "Plugin update draft kept for review; no plugins changed."; return 0; }
    if [[ "${UPDATE_RESTART_SERVICE:-}" != "$service" ]]; then
        begin_server_update "$service" || { echo "Could not stop $service; plugin update cancelled."; return 1; }
        local owns_restart=true
    else
        local owns_restart=false
    fi
    local plugin_backup
    plugin_backup="$(backup_server_files "$server_dir" plugins)"
    if python3 "$SCRIPT_DIR/lib/plugin-manager.py" apply "$server_dir" "$manifest" "$minecraft_version" "$software" "$draft_output"; then
        echo "Plugin updates installed. Backup: $plugin_backup"
    else
        echo "Plugin update failed. Backup: $plugin_backup"
        if [[ "$owns_restart" == true ]]; then finish_server_update; fi
        return 1
    fi
    if [[ "$owns_restart" == true ]]; then finish_server_update; fi
}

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
    echo "9) Update server software (auto-discover first)"
    echo "10) Show saved server info"
    echo "11) Discover/regenerate server metadata"
    echo "12) Check/update plugins"
    echo "13) Discover plugins / create manifest draft"
    echo "14) Show SFTP connection details"
    echo "15) Back"
    read -rp "Action [1-15]: " action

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
            if ! command -v mcrcon >/dev/null 2>&1; then
                print_mcrcon_install_instructions
                continue
            fi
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
            if [[ -n "$server_dir" && -d "$server_dir" ]]; then
                metadata_discover "$service" "$server_dir"
                echo "Metadata refreshed from the installed server before update."
            fi
            if [[ -z "$server_dir" || ! -d "$server_dir" ]]; then
                echo "Could not locate this server's working directory."
                continue
            fi
            game="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("game",""))' "$server_dir/server.json")"
            software="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("software",""))' "$server_dir/server.json")"
            if [[ "$game" == "minecraft" ]]; then
                echo "The server will be stopped before updating and restarted afterward (if it was running)."
                export SERVER_DIR="$server_dir" MC_TYPE="$software"
                saved="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("installed_version", d.get("requested_version","unknown")))' "$server_dir/server.json")"
                latest="$(python3 - <<'PY'
import json, urllib.request
url = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
request = urllib.request.Request(url, headers={"User-Agent": "HomeGameServerSetup/1.0"})
with urllib.request.urlopen(request, timeout=30) as response:
    print(json.load(response)["latest"]["release"])
PY
)"

                if ! select_minecraft_update_version "$saved" "$latest"; then
                    continue
                fi
                mc_version="$UPDATE_REQUESTED"
                resolved="$UPDATE_VERSION"

                printf 'Selected Minecraft version: %s\n' "$resolved"
                read -rp "Download and update $software? [y/N]: " confirm
                [[ "${confirm,,}" == "y" ]] || continue

                if ! begin_server_update "$service"; then
                    echo "Could not stop $service; update cancelled."
                    continue
                fi

                backup_dir="$(backup_server_files "$server_dir" update)"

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
                        if [[ ! -f "$stage_dir/run-forge.sh" ]]; then
                            rm -rf "$stage_dir"
                            echo "Forge update did not produce run-forge.sh."
                            finish_server_update
                            continue
                        fi
                        cp -a "$stage_dir/run-forge.sh" "$server_dir/run-forge.sh"
                        cp -a "$stage_dir/libraries" "$server_dir/" 2>/dev/null || true
                        cp -a "$stage_dir/forge-"*.jar "$server_dir/" 2>/dev/null || true
                    else
                        rm -rf "$stage_dir"
                        echo "Unsupported Minecraft software type: $software"
                        finish_server_update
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
                    if [[ "$mc_version" != "$saved" && "$software" =~ ^(paper|purpur)$ ]]; then
                        echo "Minecraft version changed; check plugins against $resolved before allowing players to join."
                        read -rp "Draft compatible plugin updates now? [y/N]: " plugin_confirm
                        if [[ "${plugin_confirm,,}" == "y" ]]; then
                            plugin_update_flow "$server_dir" "$service" "$software" || true
                        fi
                    fi
                    finish_server_update
                else
                    rm -rf "$stage_dir"
                    echo "Minecraft update failed; live server files were not changed. Backup: $backup_dir"
                    finish_server_update
                fi

            elif [[ "$game" == terraria || "$game" == tmodloader ]]; then
                app_id="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("app_id",""))' "$server_dir/server.json")"
                command -v steamcmd >/dev/null 2>&1 || { echo "steamcmd is not installed or not in PATH."; continue; }
                read -rp "Update $game with SteamCMD? [y/N]: " confirm
                [[ "${confirm,,}" == "y" ]] || continue
                if ! begin_server_update "$service"; then
                    echo "Could not stop $service; update cancelled."
                    continue
                fi
                backup_dir="$(backup_server_files "$server_dir" update)"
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
                    finish_server_update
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

            metadata_discover "$service" "$server_dir"
            ;;
        12)
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            [[ -n "$server_dir" && -f "$server_dir/server.json" ]] || { echo "No saved server metadata found."; continue; }
            game="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("game",""))' "$server_dir/server.json")"
            software="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("software",""))' "$server_dir/server.json")"
            [[ "$game" == "minecraft" && "$software" =~ ^(paper|purpur)$ ]] || { echo "Plugin updates currently support Paper and Purpur Minecraft servers only."; continue; }
            plugin_update_flow "$server_dir" "$service" "$software"
            ;;
        13)
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            [[ -n "$server_dir" && -d "$server_dir" ]] || { echo "Could not locate this server's working directory."; continue; }
            software="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("software",""))' "$server_dir/server.json" 2>/dev/null || true)"
            [[ "$software" =~ ^(paper|purpur)$ ]] || { echo "Plugin discovery currently targets Paper and Purpur servers."; continue; }
            draft="$server_dir/plugins.discovery.json"
            if python3 "$SCRIPT_DIR/lib/plugin-manager.py" discover "$server_dir" "$draft" "" "$software" >"$server_dir/.plugin-discovery-output"; then
                count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1])).get("plugins", [])))' "$draft")"
                echo "Discovered $count plugin JAR(s). Draft written to: $draft"
                echo "Review the draft, add provider/project values for plugins you want updated, then copy it to plugins.json."
            else
                echo "Plugin discovery failed."
            fi
            ;;
        14)
            server_dir="$(systemctl show -p WorkingDirectory --value "$service" 2>/dev/null)"
            service_user="$(systemctl show -p User --value "$service" 2>/dev/null)"
            service_user="${service_user:-$USER}"
            ssh_port="${SSH_PORT:-22}"
            ssh_host="${SSH_HOST:-$(hostname -f 2>/dev/null || hostname)}"
            if [[ -z "$server_dir" || ! -d "$server_dir" ]]; then
                echo "Could not locate this server's working directory."
                continue
            fi
            printf '\nSFTP connection details for %s:\n' "$service"
            printf '  Host:        %s\n' "$ssh_host"
            printf '  Port:        %s\n' "$ssh_port"
            printf '  Username:    %s\n' "$service_user"
            printf '  Remote path: %s\n' "$server_dir"
            printf '  URI:         sftp://%s@%s:%s%s\n' "$service_user" "$ssh_host" "$ssh_port" "$server_dir"
            printf '\nUse these details in FileZilla or your desktop file manager.\n'
            printf 'This manager cannot open a window on your local computer when run over SSH.\n'
            ;;
        15) continue ;;
        *) echo "Invalid action." ;;
    esac
done
