#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SERVER_DIR="$TMP/server"
mkdir -p "$SERVER_DIR" "$TMP/bin"
cat > "$TMP/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    list-unit-files) printf '%s\n' 'gameserver-minecraft-purpur-test.service enabled' ;;
    is-active) printf 'inactive\n' ;;
    is-enabled) printf 'enabled\n' ;;
    show)
        if [[ "$3" == "User" ]]; then
            printf 'minecraft\n'
        elif [[ "$3" == "WorkingDirectory" ]]; then
            printf '%s\n' "$SERVER_DIR"
        fi
        ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$TMP/bin/systemctl"

printf '1\n14\nq\n' | PATH="$TMP/bin:$PATH" SERVER_DIR="$SERVER_DIR" SSH_HOST='game.example.test' SSH_PORT=2222 bash "$ROOT/run.sh" >"$TMP/output" 2>&1 || true
grep -q 'Username:    minecraft' "$TMP/output"
grep -q "Port:        2222" "$TMP/output"
grep -q 'Remote path:' "$TMP/output"
grep -q 'sftp://minecraft@game.example.test:2222' "$TMP/output"
echo 'ok - SFTP connection details'