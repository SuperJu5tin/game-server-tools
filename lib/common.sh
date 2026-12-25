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

save_server_metadata() {
    # Arguments: server directory, JSON object string.
    local server_dir="$1"
    local json="$2"
    python3 - "$server_dir/server.json" "$json" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
try:
    data = json.loads(sys.argv[2])
    if not isinstance(data, dict):
        raise ValueError("metadata must be a JSON object")
except (json.JSONDecodeError, ValueError) as exc:
    raise SystemExit(f"Invalid server metadata: {exc}")
path.write_text(json.dumps(data, indent=2) + "\n")
PY
}

slugify() {
    # Keep directory and service names predictable and safe.
    local value="${1,,}"
    value="${value// /-}"
    value="$(printf '%s' "$value" | tr -cd 'a-z0-9_-')"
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
