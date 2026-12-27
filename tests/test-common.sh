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

check_slugify() {
    [[ "$(slugify 'My Survival!' )" == "my-survival" ]]
}

check_minecraft_update_choices() {
    select_minecraft_update_version '1.21.4' '1.21.11' <<< '2' >/dev/null
    [[ "$UPDATE_VERSION" == "1.21.4" && "$UPDATE_REQUESTED" == "1.21.4" ]]
}

check_minecraft_specific_version() {
    select_minecraft_update_version '1.21.4' '1.21.11' <<< $'3\n1.20.1' >/dev/null
    [[ "$UPDATE_VERSION" == "1.20.1" && "$UPDATE_REQUESTED" == "1.20.1" ]]
}

check_metadata_merge() {
    local dir="$TMP/merge"
    mkdir -p "$dir"
    save_server_metadata "$dir" '{"game":"minecraft","rcon_password":"secret"}'
    save_server_metadata "$dir" '{"software":"paper","server_port":25570}'
    python3 - "$dir/server.json" <<'PY'
import json, sys
x=json.load(open(sys.argv[1]))
assert x["game"] == "minecraft"
assert x["rcon_password"] == "secret"
assert x["software"] == "paper"
assert x["server_port"] == 25570
PY
}

check_discovery_vanilla() {
    local dir="$TMP/minecraft-vanilla"
    mkdir -p "$dir"
    touch "$dir/server.jar"
    cat > "$dir/server.properties" <<'EOF'
server-port=25570
rcon.port=25576
rcon.password=testpass
enable-rcon=true
difficulty=hard
EOF
    metadata_discover 'gameserver-minecraft-vanilla-test' "$dir"
    python3 - "$dir/server.json" <<'PY'
import json, sys
x=json.load(open(sys.argv[1]))
assert x["game"] == "minecraft"
assert x["software"] == "vanilla"
assert x["server_port"] == 25570
assert x["rcon_password"] == "testpass"
assert x["rcon_enabled"] is True
PY
}

check_discovery_purpur_from_service_name() {
    local dir="$TMP/minecraft-purpur-recovery"
    mkdir -p "$dir"
    touch "$dir/server.jar"
    metadata_discover 'gameserver-minecraft-purpur-recovery' "$dir"
    python3 - "$dir/server.json" "$dir/.server-software" <<'PY'
import json, sys
metadata = json.load(open(sys.argv[1]))
assert metadata["software"] == "purpur"
assert open(sys.argv[2]).read().strip() == "purpur"
PY
}

check_discovery_fabric() {
    local dir="$TMP/minecraft-fabric"
    mkdir -p "$dir"
    touch "$dir/fabric-server-launch.jar"
    metadata_discover 'gameserver-minecraft-fabric-test' "$dir"
    python3 - "$dir/server.json" <<'PY'
import json, sys
x=json.load(open(sys.argv[1]))
assert x["software"] == "fabric"
PY
}

check_discovery_forge() {
    local dir="$TMP/minecraft-forge"
    mkdir -p "$dir"
    touch "$dir/run-forge.sh"
    metadata_discover 'gameserver-minecraft-forge-test' "$dir"
    python3 - "$dir/server.json" <<'PY'
import json, sys
x=json.load(open(sys.argv[1]))
assert x["software"] == "forge"
PY
}

check_discovery_steam() {
    local dir="$TMP/terraria"
    mkdir -p "$dir"
    metadata_discover 'gameserver-terraria-test' "$dir"
    python3 - "$dir/server.json" <<'PY'
import json, sys
x=json.load(open(sys.argv[1]))
assert x["game"] == "terraria"
assert x["app_id"] == "105600"
assert x["update_method"] == "steamcmd"
PY
}

check_backup_helper() {
    local dir="$TMP/backup"
    mkdir -p "$dir/world"
    echo data > "$dir/world/world.dat"
    local backup
    backup="$(backup_server_files "$dir" test)"
    [[ -f "$backup/files-before-update.tgz" ]]
    tar -tzf "$backup/files-before-update.tgz" >/dev/null
    ! tar -tzf "$backup/files-before-update.tgz" | grep -q '^\./world/'
}

check_update_stop_restart_if_active() {
    local dir="$TMP/update-active"
    mkdir -p "$dir/bin"
    cat > "$dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == is-active ]] && { echo active; exit 0; }
exit 0
EOF
    cat > "$dir/bin/sudo" <<EOF
#!/usr/bin/env bash
echo "sudo \$*" >> "$dir/events"
exit 0
EOF
    chmod +x "$dir/bin/systemctl" "$dir/bin/sudo"
    PATH="$dir/bin:$PATH"
    UPDATE_RESTART_SERVICE=""
    UPDATE_WAS_ACTIVE=false
    begin_server_update sample.service
    [[ "$UPDATE_RESTART_SERVICE" == sample.service && "$UPDATE_WAS_ACTIVE" == true ]] || return 1
    finish_server_update
    [[ "$(cat "$dir/events")" == $'sudo systemctl stop sample.service\nsudo systemctl start sample.service' ]]
}

check_update_stays_stopped_if_inactive() {
    local dir="$TMP/update-inactive"
    mkdir -p "$dir/bin"
    cat > "$dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == is-active ]] && { echo inactive; exit 3; }
exit 0
EOF
    cat > "$dir/bin/sudo" <<EOF
#!/usr/bin/env bash
echo "sudo \$*" >> "$dir/events"
exit 0
EOF
    chmod +x "$dir/bin/systemctl" "$dir/bin/sudo"
    PATH="$dir/bin:$PATH"
    UPDATE_RESTART_SERVICE=""
    UPDATE_WAS_ACTIVE=false
    begin_server_update sample.service
    finish_server_update
    [[ "$(cat "$dir/events")" == 'sudo systemctl stop sample.service' ]]
}

check 'slugify' check_slugify
check 'Minecraft update choice keeps current version' check_minecraft_update_choices
check 'Minecraft update choice accepts specific version' check_minecraft_specific_version
check 'metadata merge' check_metadata_merge
check 'Vanilla discovery' check_discovery_vanilla
check 'Purpur discovery from service name' check_discovery_purpur_from_service_name
check 'Fabric discovery' check_discovery_fabric
check 'Forge discovery' check_discovery_forge
check 'Terraria discovery' check_discovery_steam
check 'backup helper' check_backup_helper
check 'updates stop and restart previously active service' check_update_stop_restart_if_active
check 'updates do not start previously inactive service' check_update_stays_stopped_if_inactive

printf '\n%d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
