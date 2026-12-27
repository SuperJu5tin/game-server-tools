#!/usr/bin/env bash
# Shared helpers used by each game module.

set -Eeuo pipefail

BASE_DIR="/opt/game-servers"
TOOLS_DIR="${TOOLS_DIR:-$HOME/game-server-tools}"
SERVICE_PREFIX="gameserver"

die() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

print_mcrcon_install_instructions() {
    cat <<'EOF'

mcrcon is not installed or is not available in PATH.

On Ubuntu/Debian, try the distro package first:
  sudo apt update
  sudo apt install mcrcon

If your distribution does not provide mcrcon, build the official client from source:
  sudo apt update
  sudo apt install git build-essential
  git clone https://github.com/Tiiffi/mcrcon.git /tmp/mcrcon
  make -C /tmp/mcrcon
  sudo install -m 0755 /tmp/mcrcon/mcrcon /usr/local/bin/mcrcon
  rm -rf /tmp/mcrcon

Then verify it is available:
  mcrcon -v

EOF
}

select_minecraft_update_version() {
    # Sets UPDATE_VERSION and UPDATE_REQUESTED. Returns 1 for cancellation.
    local current="$1"
    local latest="$2"
    local choice specific

    printf '\nInstalled Minecraft version: %s\n' "$current"
    printf 'Latest Minecraft release:    %s\n\n' "$latest"
    echo '1) Update to latest Minecraft release'
    echo '2) Keep Minecraft version and update server software'
    echo '3) Install a specific Minecraft version'
    echo '4) Cancel'
    read -rp 'Update choice [1-4]: ' choice

    case "$choice" in
        1)
            UPDATE_VERSION="$latest"
            UPDATE_REQUESTED="latest"
            ;;
        2)
            if [[ ! "$current" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
                echo "The current Minecraft version is not known. Choose option 1 or 3."
                return 1
            fi
            UPDATE_VERSION="$current"
            UPDATE_REQUESTED="$current"
            ;;
        3)
            read -rp 'Minecraft version (for example 1.21.4): ' specific
            [[ "$specific" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || {
                echo "Use a release version such as 1.21.4."
                return 1
            }
            UPDATE_VERSION="$specific"
            UPDATE_REQUESTED="$specific"
            ;;
        4|*)
            return 1
            ;;
    esac
}

save_server_metadata() {
    # Arguments: server directory, JSON object string or no object to merge stdin.
    local server_dir="$1"
    local json="${2:-}"
    python3 - "$server_dir/server.json" "$json" <<'PY'
import json, sys
from pathlib import Path

path = Path(sys.argv[1])
arg = sys.argv[2]
try:
    incoming = json.loads(arg) if arg else json.load(sys.stdin)
    if not isinstance(incoming, dict):
        raise ValueError("metadata must be a JSON object")
except (json.JSONDecodeError, ValueError) as exc:
    raise SystemExit(f"Invalid server metadata: {exc}")

existing = {}
if path.exists():
    try:
        loaded = json.loads(path.read_text())
        if isinstance(loaded, dict):
            existing = loaded
    except json.JSONDecodeError:
        pass

existing.update(incoming)
path.parent.mkdir(parents=True, exist_ok=True)
path.write_text(json.dumps(existing, indent=2, sort_keys=True) + "\n")
PY
}

metadata_get() {
    local server_dir="$1"
    local key="$2"
    python3 - "$server_dir/server.json" "$key" <<'PY'
import json, sys
try:
    data = json.load(open(sys.argv[1]))
    print(data.get(sys.argv[2], ""))
except (FileNotFoundError, json.JSONDecodeError, OSError):
    print("")
PY
}

slugify() {
    # Keep directory and service names predictable and safe.
    local value="${1,,}"
    value="${value// /-}"
    value="$(printf '%s' "$value" | tr -cd 'a-z0-9_-')"
    value="$(printf '%s' "$value" | sed 's/-\{2,\}/-/g; s/^-*//; s/-*$//')"
    [[ -n "$value" ]] || die "The server name must contain letters or numbers."
    printf '%s' "$value"
}

ensure_base_dir() {
    sudo mkdir -p "$BASE_DIR"
    sudo chown "$RUN_USER":"$RUN_GROUP" "$BASE_DIR"
}

create_service() {
    # Arguments: service name, server directory, description, launch command.
    local service_name="$1"
    local server_dir="$2"
    local description="$3"
    local launch_command="$4"
    local unit_file="/etc/systemd/system/${service_name}.service"

    [[ ! -e "$unit_file" ]] || die "Service already exists: ${service_name}.service"

    sudo tee "$unit_file" >/dev/null <<EOF
[Unit]
Description=$description
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$RUN_USER
Group=$RUN_GROUP
WorkingDirectory=$server_dir
ExecStart=$launch_command
Restart=on-failure
RestartSec=10
KillSignal=SIGINT
TimeoutStopSec=60
SuccessExitStatus=0 130 143
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF

    sudo systemctl daemon-reload
    printf '\nCreated %s.service\n' "$service_name"
    printf 'Enable and start it with:\n  sudo systemctl enable --now %s\n' "$service_name"
}

finish_server() {
    # Arguments: server directory, service name.
    local server_dir="$1"
    local service_name="$2"
    sudo chown -R "$RUN_USER":"$RUN_GROUP" "$server_dir"
    printf '\nServer files: %s\n' "$server_dir"
    printf 'Service:      %s.service\n' "$service_name"
    printf '\nUseful commands:\n'
    printf '  sudo systemctl enable --now %s\n' "$service_name"
    printf '  sudo systemctl status %s\n' "$service_name"
    printf '  sudo journalctl -u %s -f\n' "$service_name"
    printf '  sudo systemctl stop %s\n' "$service_name"
}

update_restart_if_needed() {
    local service="${UPDATE_RESTART_SERVICE:-}"
    local was_active="${UPDATE_WAS_ACTIVE:-false}"
    [[ -n "$service" ]] || return 0
    UPDATE_RESTART_SERVICE=""
    UPDATE_WAS_ACTIVE="false"
    if [[ "$was_active" == true ]] && ! sudo systemctl start "$service"; then
        printf 'Warning: update finished but could not restart %s. Start it manually.\n' "$service" >&2
        return 1
    fi
}

begin_server_update() {
    local service="$1"
    if [[ "$(systemctl is-active "$service" 2>/dev/null || true)" == "active" ]]; then
        UPDATE_WAS_ACTIVE="true"
    else
        UPDATE_WAS_ACTIVE="false"
    fi
    sudo systemctl stop "$service" || return 1
    UPDATE_RESTART_SERVICE="$service"
    trap 'update_restart_if_needed' EXIT
}

finish_server_update() {
    update_restart_if_needed || true
    trap - EXIT
}

backup_server_files() {
    # Arguments: server directory, backup label.
    # Creates a timestamped, compressed snapshot outside live world/logs.
    local server_dir="$1"
    local label="${2:-update}"
    label="$(printf '%s' "$label" | tr -cd 'a-zA-Z0-9_-')"
    [[ -n "$label" ]] || label="update"
    local backup_dir="$server_dir/backups/${label}-$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$backup_dir"
    tar -czf "$backup_dir/files-before-update.tgz" \
        -C "$server_dir" \
        --exclude=backups --exclude=world* --exclude='*.log' --exclude=logs \
        .
    printf '%s\n' "$backup_dir"
}
