#!/usr/bin/env bash
# Installs Terraria Dedicated Server through SteamCMD.
# SteamCMD's Terraria app contains the dedicated server files.

set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

require_command steamcmd
require_command sudo

read -rp "Server name (e.g. friends): " SERVER_NAME
SLUG="$(slugify "$SERVER_NAME")"
SERVER_DIR="$BASE_DIR/terraria/$SLUG"
SERVICE_NAME="gameserver-terraria-$SLUG"
[[ ! -e "$SERVER_DIR" ]] || die "Server directory already exists: $SERVER_DIR"

ensure_base_dir
mkdir -p "$SERVER_DIR"

# App 105600 is Terraria. SteamCMD installs/updates the Linux dedicated-server files.
steamcmd +force_install_dir "$SERVER_DIR" +login anonymous +app_update 105600 validate +quit

SERVER_BIN="$(find "$SERVER_DIR" -type f \( -name 'TerrariaServer.bin.x86_64' -o -name 'TerrariaServer.bin.x86' \) -print -quit)"
[[ -n "$SERVER_BIN" ]] || die "Terraria server binary was not found after SteamCMD installation."

cat > "$SERVER_DIR/serverconfig.txt" <<'CFG'
# Terraria dedicated server configuration.
# Change these values before starting the service.
world=
autocreate=2
worldname=MyWorld
difficulty=0
maxplayers=8
port=7777
password=
motd=Welcome!
secure=1
language=en-US
CFG

cat > "$SERVER_DIR/run.sh" <<RUNEOF
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$SERVER_DIR"
exec "$SERVER_BIN" -config "$SERVER_DIR/serverconfig.txt"
RUNEOF
chmod +x "$SERVER_DIR/run.sh"

save_server_metadata "$SERVER_DIR" "$(python3 - "$SERVICE_NAME" "$SERVER_DIR" <<'PY'
import json, sys
from datetime import datetime, timezone
print(json.dumps({
    "game": "terraria",
    "software": "terraria",
    "app_id": "105600",
    "update_method": "steamcmd",
    "service": sys.argv[1],
    "working_directory": sys.argv[2],
    "updated_at": datetime.now(timezone.utc).isoformat()
}))
PY
)"

create_service "$SERVICE_NAME" "$SERVER_DIR" "Terraria - $SLUG" "$SERVER_DIR/run.sh"
finish_server "$SERVER_DIR" "$SERVICE_NAME"
printf '\nEdit %s/serverconfig.txt before starting.\n' "$SERVER_DIR"
