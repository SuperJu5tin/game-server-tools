#!/usr/bin/env bash
# Creates one Minecraft server and its systemd unit.

set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

require_command curl
require_command python3
require_command java
require_command sudo

echo "Minecraft server software:"
echo "1) Vanilla"
echo "2) Paper"
echo "3) Forge"
echo "4) Fabric"
echo "5) Purpur"
read -rp "Choose software [1-5]: " TYPE_CHOICE

case "$TYPE_CHOICE" in
    1) MC_TYPE="vanilla" ;;
    2) MC_TYPE="paper" ;;
    3) MC_TYPE="forge" ;;
    4) MC_TYPE="fabric" ;;
    5) MC_TYPE="purpur" ;;
    *) die "Invalid Minecraft software selection." ;;
esac

read -rp "Server name (e.g. survival): " SERVER_NAME
SLUG="$(slugify "$SERVER_NAME")"
read -rp "Minecraft version [latest]: " MC_VERSION
MC_VERSION="${MC_VERSION:-latest}"

if [[ "$MC_VERSION" != "latest" && ! "$MC_VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
    die "Use 'latest' or a release version such as 1.21.4."
fi

read -rp "Server port [25565]: " MC_PORT
MC_PORT="${MC_PORT:-25565}"
read -rp "RCON port [25575]: " RCON_PORT
RCON_PORT="${RCON_PORT:-25575}"
read -rp "RCON password [rcon]: " RCON_PASSWORD
RCON_PASSWORD="${RCON_PASSWORD:-rcon}"
read -rp "Difficulty (peaceful/easy/normal/hard) [normal]: " DIFFICULTY
DIFFICULTY="${DIFFICULTY:-normal}"

[[ "$MC_PORT" =~ ^[0-9]+$ ]] && (( MC_PORT >= 1 && MC_PORT <= 65535 )) || die "Server port must be between 1 and 65535."
[[ "$RCON_PORT" =~ ^[0-9]+$ ]] && (( RCON_PORT >= 1 && RCON_PORT <= 65535 )) || die "RCON port must be between 1 and 65535."
[[ "$DIFFICULTY" =~ ^(peaceful|easy|normal|hard)$ ]] || die "Difficulty must be peaceful, easy, normal, or hard."
[[ "$RCON_PASSWORD" =~ ^[a-zA-Z0-9._-]+$ ]] || die "RCON password may contain only letters, numbers, dots, underscores, and hyphens."

SERVER_DIR="$BASE_DIR/minecraft/${MC_TYPE}-${SLUG}"
SERVICE_NAME="gameserver-minecraft-${MC_TYPE}-${SLUG}"
[[ ! -e "$SERVER_DIR" ]] || die "Server directory already exists: $SERVER_DIR"

ensure_base_dir
mkdir -p "$SERVER_DIR"
export SERVER_DIR MC_TYPE MC_VERSION

bash "$SCRIPT_DIR/games/minecraft/install.sh"

RESOLVED_MC_VERSION="$(python3 - "$MC_VERSION" <<'PY'
import json, sys, urllib.request
requested = sys.argv[1]
if requested != "latest":
    print(requested)
else:
    url = "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
    request = urllib.request.Request(url, headers={"User-Agent": "HomeGameServerSetup/1.0"})
    with urllib.request.urlopen(request, timeout=30) as response:
        manifest = json.load(response)
    print(manifest["latest"]["release"])
PY
)"

cat > "$SERVER_DIR/server.properties" <<EOF
server-port=$MC_PORT
rcon.port=$RCON_PORT
rcon.password=$RCON_PASSWORD
enable-rcon=true
difficulty=$DIFFICULTY
authenticating-proxy.host=
EOF

# Create a guarded launcher. EULA must be accepted manually before first start.
cat > "$SERVER_DIR/run.sh" <<'RUNEOF'
#!/usr/bin/env bash
set -Eeuo pipefail
DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
MC_TYPE="__MC_TYPE__"

if [[ "$MC_TYPE" == "forge" ]]; then
    EULA_FILE="$DIR/eula.txt"
    [[ -f "$EULA_FILE" ]] || { echo "Missing $EULA_FILE"; exit 1; }
    grep -q '^eula=true$' "$EULA_FILE" || { echo "Accept the Minecraft EULA in $EULA_FILE before starting."; exit 1; }
    cd "$DIR"
    exec bash ./run-forge.sh nogui
else
    EULA_FILE="$DIR/eula.txt"
    [[ -f "$EULA_FILE" ]] || { echo "Missing $EULA_FILE"; exit 1; }
    grep -q '^eula=true$' "$EULA_FILE" || { echo "Accept the Minecraft EULA in $EULA_FILE before starting."; exit 1; }
    cd "$DIR"
    case "$MC_TYPE" in
        vanilla|paper|purpur)
            exec java -Xms2G -Xmx4G -jar server.jar nogui
            ;;
        fabric)
            exec java -Xms2G -Xmx4G -jar fabric-server-launch.jar nogui
            ;;
        *)
            echo "Unknown Minecraft server type: $MC_TYPE" >&2
            exit 1
            ;;
    esac
fi
RUNEOF
sed -i "s/__MC_TYPE__/$MC_TYPE/g" "$SERVER_DIR/run.sh"
chmod +x "$SERVER_DIR/run.sh"
printf '%s\n' "$MC_TYPE" > "$SERVER_DIR/.server-software"

save_server_metadata "$SERVER_DIR" "$(python3 - "$MC_TYPE" "$MC_VERSION" "$RESOLVED_MC_VERSION" "$MC_PORT" "$RCON_PORT" "$RCON_PASSWORD" "$DIFFICULTY" "$SERVICE_NAME" "$SERVER_DIR" <<'PY'
import json, sys
from datetime import datetime, timezone
print(json.dumps({
    "game": "minecraft",
    "software": sys.argv[1],
    "requested_version": sys.argv[2],
    "installed_version": sys.argv[3],
    "server_port": int(sys.argv[4]),
    "rcon_port": int(sys.argv[5]),
    "rcon_password": sys.argv[6],
    "difficulty": sys.argv[7],
    "service": sys.argv[8],
    "working_directory": sys.argv[9],
    "software_marker": ".server-software",
    "updated_at": datetime.now(timezone.utc).isoformat()
}))
PY
)"

create_service "$SERVICE_NAME" "$SERVER_DIR" "Minecraft ($MC_TYPE) - $SLUG" "$SERVER_DIR/run.sh"
finish_server "$SERVER_DIR" "$SERVICE_NAME"

printf '\nBefore starting:\n'
printf '  1. Review %s/eula.txt and set eula=true only if you agree.\n' "$SERVER_DIR"
printf '  2. Review server.properties and adjust settings.\n'
printf '  3. Start with: sudo systemctl enable --now %s\n' "$SERVICE_NAME"
