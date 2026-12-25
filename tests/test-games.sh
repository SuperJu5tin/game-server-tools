#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/lib/common.sh"
source "$ROOT/lib/metadata.sh"

pass=0
fail=0
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

check() {
    local name="$1"; shift
    if "$@"; then
        printf 'ok - %s\n' "$name"; ((pass += 1))
    else
        printf 'not ok - %s\n' "$name"; ((fail += 1))
    fi
}

check_minecraft_variants() {
    local base="$TMP/minecraft" name dir
    mkdir -p "$base"
    for name in vanilla fabric forge paper purpur; do
        dir="$base/$name"; mkdir -p "$dir"
        case "$name" in
            vanilla) touch "$dir/server.jar" ;;
            fabric) touch "$dir/fabric-server-launch.jar" ;;
            forge) touch "$dir/run-forge.sh" ;;
            paper) touch "$dir/paper-1.21.jar" ;;
            purpur) touch "$dir/purpur-1.21.jar" ;;
        esac
        cat > "$dir/server.properties" <<'EOF'
server-port=25570
rcon.port=25576
rcon.password=testpass
enable-rcon=true
difficulty=hard
EOF
        metadata_discover "gameserver-minecraft-${name}-test" "$dir"
    done
    python3 - "$base" <<'PY'
import json, sys
from pathlib import Path
base = Path(sys.argv[1])
for kind in ('vanilla','fabric','forge','paper','purpur'):
    data = json.loads((base/kind/'server.json').read_text())
    assert data['game'] == 'minecraft'
    assert data['software'] == kind
    assert data['server_port'] == 25570
    assert data['rcon_port'] == 25576
    assert data['rcon_password'] == 'testpass'
    assert data['rcon_enabled'] is True
PY
}

check_terraria() {
    local dir="$TMP/terraria"
    mkdir -p "$dir"
    cat > "$dir/serverconfig.txt" <<'EOF'
port=7777
maxplayers=8
difficulty=1
EOF
    metadata_discover 'gameserver-terraria-test' "$dir"
    python3 - "$dir/server.json" <<'PY'
import json, sys
x = json.load(open(sys.argv[1]))
assert x['game'] == 'terraria'
assert x['app_id'] == '105600'
assert x['update_method'] == 'steamcmd'
PY
}

check_tmodloader() {
    local dir="$TMP/tmodloader"
    mkdir -p "$dir"
    metadata_discover 'gameserver-tmodloader-test' "$dir"
    python3 - "$dir/server.json" <<'PY'
import json, sys
x = json.load(open(sys.argv[1]))
assert x['game'] == 'tmodloader'
assert x['app_id'] == '1281930'
assert x['update_method'] == 'steamcmd'
PY
}

check 'Minecraft variants' check_minecraft_variants
check 'Terraria metadata' check_terraria
check 'tModLoader metadata' check_tmodloader

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
