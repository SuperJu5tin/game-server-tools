#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Reproduce action 11 with a Purpur-style server and a mocked systemctl.
SERVER_DIR="$TMP/server"
mkdir -p "$SERVER_DIR" "$TMP/bin"
touch "$SERVER_DIR/server.jar"
cat > "$SERVER_DIR/server.properties" <<'EOF'
server-port=25570
rcon.port=25576
rcon.password=testpass
enable-rcon=true
difficulty=hard
EOF
cat > "$TMP/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    list-unit-files) printf '%s\n' 'gameserver-minecraft-purpur-dec-2026.service enabled' ;;
    is-active) printf 'inactive\n' ;;
    is-enabled) printf 'enabled\n' ;;
    show) printf '%s\n' "$SERVER_DIR" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/systemctl"

# Action 11 must complete and write valid metadata rather than raising an
# AttributeError from calling .exists() on glob.glob()'s list result.
printf '1\n11\nq\n' | PATH="$TMP/bin:$PATH" SERVER_DIR="$SERVER_DIR" bash "$ROOT/run.sh" >"$TMP/output"

python3 - "$SERVER_DIR/server.json" <<'PY'
import json, sys
metadata = json.loads(open(sys.argv[1]).read())
assert metadata["game"] == "minecraft"
assert metadata["software"] == "vanilla"
assert metadata["server_port"] == 25570
assert metadata["rcon_enabled"] is True
PY

echo 'ok - manager metadata discovery action'

# The missing-client path must explain how to install mcrcon.
printf '1\n8\nq\n' | PATH="$TMP/bin:/usr/bin:/bin" SERVER_DIR="$SERVER_DIR" bash "$ROOT/run.sh" >"$TMP/mcrcon-output"
grep -q 'sudo apt install mcrcon' "$TMP/mcrcon-output"
grep -q 'github.com/Tiiffi/mcrcon' "$TMP/mcrcon-output"
echo 'ok - mcrcon installation instructions'
