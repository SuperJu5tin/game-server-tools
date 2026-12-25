#!/usr/bin/env bash
# Installs tModLoader's dedicated server using SteamCMD.
# Steam app ID 1281930 is tModLoader.

set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

require_command steamcmd
require_command sudo

read -rp "Server name (e.g. modded): " SERVER_NAME
SLUG="$(slugify "$SERVER_NAME")"
SERVER_DIR="$BASE_DIR/tmodloader/$SLUG"
SERVICE_NAME="gameserver-tmodloader-$SLUG"
[[ ! -e "$SERVER_DIR" ]] || die "Server directory already exists: $SERVER_DIR"

ensure_base_dir
mkdir -p "$SERVER_DIR"

steamcmd +force_install_dir "$SERVER_DIR" +login anonymous +app_update 1281930 validate +quit

SERVER_SCRIPT="$(find "$SERVER_DIR" -type f -iname 'start-tModLoaderServer.sh' -print -quit)"
if [[ -z "$SERVER_SCRIPT" ]]; then
    SERVER_SCRIPT="$(find "$SERVER_DIR" -type f -iname '*Server*.sh' -print -quit)"
fi
[[ -n "$SERVER_SCRIPT" ]] || die "Could not find the tModLoader server launch script. Inspect $SERVER_DIR and update this module for the installed release."

chmod +x "$SERVER_SCRIPT"
cat > "$SERVER_DIR/run.sh" <<RUNEOF
#!/usr/bin/env bash
set -Eeuo pipefail
cd "$SERVER_DIR"
exec bash "$SERVER_SCRIPT"
RUNEOF
chmod +x "$SERVER_DIR/run.sh"

save_server_metadata "$SERVER_DIR" "$(python3 - "$SERVICE_NAME" "$SERVER_DIR" <<'PY'
import json, sys
from datetime import datetime, timezone
print(json.dumps({
    "game": "tmodloader",
    "software": "tmodloader",
    "app_id": "1281930",
    "update_method": "steamcmd",
    "service": sys.argv[1],
    "working_directory": sys.argv[2],
    "updated_at": datetime.now(timezone.utc).isoformat()
}))
PY
)"

create_service "$SERVICE_NAME" "$SERVER_DIR" "tModLoader - $SLUG" "$SERVER_DIR/run.sh"
finish_server "$SERVER_DIR" "$SERVICE_NAME"
printf '\nThe first launch may prompt for server settings. Check the service journal:\n'
printf '  sudo journalctl -u %s -f\n' "$SERVICE_NAME"
