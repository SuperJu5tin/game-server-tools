# Game Server Tools

A small CLI-first systemd manager for Minecraft, Terraria, and tModLoader.

## Install

Extract this folder somewhere under your home directory, then:

```bash
cd ~/game-server-tools
chmod +x new-server.sh run.sh games/*/*.sh
./new-server.sh
```

Run `./run.sh` to manage installed servers. Select a server to start, stop, inspect logs, update server software, manage Paper/Purpur plugins, discover plugins, or view SFTP connection details.

- The server action menu is:

1. Start
2. Stop
3. Restart
4. Status
5. Live logs
6. Enable on boot
7. Disable on boot
8. Open mcrcon (Minecraft only)
9. Update server software/version (auto-discovers server metadata first)
10. Show saved server info
11. Discover/regenerate server metadata (optional)
12. Check and draft compatible plugin updates (Paper/Purpur)
13. Discover plugins / create inventory draft
14. Show SFTP connection details

During Minecraft setup you can configure:

- Server port (default `25565`)
- RCON port (default `25575`)
- RCON password (default `rcon`)
- Difficulty (default `normal`)

RCON is enabled automatically. The password is stored in `server.properties` and `server.json`; restrict filesystem access because both contain the credential.

The manager records the selected Minecraft implementation in both `server.json` and a small `.server-software` marker in the instance directory. During recovery, discovery prefers existing metadata, then the marker file, then the implementation embedded in the systemd service name, and finally launcher filenames. This keeps Paper, Purpur, and Vanilla distinguishable even when their launcher is named `server.jar`.

The manager can show connection details for opening an instance in FileZilla or another local SFTP client. Choose **Show SFTP connection details** from the server menu. It prints the SSH host, port, service user, remote path, and an `sftp://` URI. When the manager is running through SSH, it prints the details instead of trying to open a graphical window on the remote server. Set `SSH_HOST` or `SSH_PORT` before launching if the detected hostname or port is not the address you use from your computer.

Minecraft plugin updates (Paper/Purpur) can be managed with action 12 using a per-server `plugins.json` manifest. Action 13 performs a first-pass scan of `plugins/*.jar`, reads Bukkit/Paper plugin metadata, and writes `plugins.discovery.json` as a draft. Review it and fill in provider/project values before copying it to `plugins.json`. The first version supports Modrinth and Hangar projects, checks compatibility with the saved Minecraft version, creates a compressed backup, stops the service, downloads safely, and restarts it if it was running. Choose **Update to latest Minecraft release** for a normal release update, **Keep Minecraft version and update server software** to refresh Purpur/Paper/Forge/Fabric while staying on the same Minecraft release, or **Install a specific Minecraft version** to pin or downgrade.

Updates are staged before replacing the live launcher/jar where possible. Terraria and tModLoader updates use SteamCMD. The update action automatically refreshes server metadata instead of requiring a separate discovery step. Updates stop the service before touching server files and restart it only if it was running before. On Paper/Purpur, plugin update drafts query Modrinth and Hangar for releases compatible with both the installed Minecraft version and server software. Action 12 displays and saves the proposed plugin updates in `plugins.update-draft.json`, then asks before applying that exact draft. After changing Minecraft versions, check plugins against the new release before allowing players to join; the manager offers to draft compatible plugin updates, but does not silently install them. Before each software update, the manager creates `backups/update-<timestamp>/files-before-update.tgz` with gzip compression. World directories and log files are excluded from these update snapshots to reduce disk usage; maintain separate world backups for recovery.

## Requirements

Ubuntu/Debian packages:

```bash
sudo apt update
sudo apt install curl python3 openjdk-21-jre-headless
```

For Minecraft RCON access, select **Open mcrcon** in `run.sh`. If it is missing, the manager prints installation instructions. You can install the packaged version on Ubuntu/Debian:

```bash
sudo apt update
sudo apt install mcrcon
```

If your distribution does not package it, build the official client from source:

```bash
sudo apt update
sudo apt install git build-essential
git clone https://github.com/Tiiffi/mcrcon.git /tmp/mcrcon
make -C /tmp/mcrcon
sudo install -m 0755 /tmp/mcrcon/mcrcon /usr/local/bin/mcrcon
rm -rf /tmp/mcrcon
mcrcon -v
```

Minecraft Java requirements vary by Minecraft release. Use the Java version required by the specific Minecraft release; newer versions may require a newer JRE.

Terraria and tModLoader modules require SteamCMD. On Ubuntu, if SteamCMD is not available in your enabled repositories, enable Multiverse and i386 support first:

```bash
sudo dpkg --add-architecture i386
sudo add-apt-repository multiverse
sudo apt update
sudo apt install steamcmd
```

## Where servers live

- Minecraft: `/opt/game-servers/minecraft/<software>-<name>/`
- Terraria: `/opt/game-servers/terraria/<name>/`
- tModLoader: `/opt/game-servers/tmodloader/<name>/`

## systemd commands

```bash
sudo systemctl enable --now gameserver-minecraft-paper-survival
sudo systemctl status gameserver-minecraft-paper-survival
sudo journalctl -u gameserver-minecraft-paper-survival -f
sudo systemctl stop gameserver-minecraft-paper-survival
```

## Tests

Run the local fixture suite; it does not require systemd, SteamCMD, Java, or network access:

```bash
bash tests/run.sh
```

The suite checks shell and embedded-Python syntax, shared metadata/backup helpers, and representative Minecraft, Terraria, and tModLoader layouts.

See [CONTRIBUTING.md](CONTRIBUTING.md) for repository safety conventions, including the policy on forceful file deletion.

## Important notes

- Minecraft creates `eula.txt` with `eula=false`. Read and accept the Minecraft EULA yourself before setting it to `true`.
- Review `server.properties`, Terraria `serverconfig.txt`, and tModLoader's first-run configuration before opening the server to players.
- Automatic update backups are local recovery snapshots; continue to maintain separate off-host/world backups for disaster recovery.
- Do not expose game ports directly to the internet without appropriate firewall rules and a plan for your ISP's inbound-port restrictions.
- The tModLoader SteamCMD layout can change between releases. If its module cannot locate the server launcher, inspect the installed directory and adjust `games/tmodloader/create.sh`.
- These scripts create system services but do not configure firewall rules, router port forwarding, backups, or public tunnels.
