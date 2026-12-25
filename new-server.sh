#!/usr/bin/env bash
# Main entry point. Game-specific logic lives under games/.

set -Eeuo pipefail
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
TOOLS_DIR="$SCRIPT_DIR"

if [[ $EUID -eq 0 ]]; then
    echo "Please run this script as your normal user, not with sudo."
    exit 1
fi

export RUN_USER="${SUDO_USER:-$USER}"
export RUN_GROUP="$(id -gn "$RUN_USER")"
export TOOLS_DIR

source "$SCRIPT_DIR/lib/common.sh"

printf '\n=== Game Server Creator ===\n\n'
echo "1) Minecraft"
echo "2) Terraria"
echo "3) tModLoader"
read -rp "Choose a game [1-3]: " GAME_CHOICE

case "$GAME_CHOICE" in
    1) exec bash "$SCRIPT_DIR/games/minecraft/create.sh" ;;
    2) exec bash "$SCRIPT_DIR/games/terraria/create.sh" ;;
    3) exec bash "$SCRIPT_DIR/games/tmodloader/create.sh" ;;
    *) die "Invalid selection." ;;
esac
