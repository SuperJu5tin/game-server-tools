#!/usr/bin/env bash
# Downloads the selected Minecraft server implementation.
# Expects SERVER_DIR, MC_TYPE and MC_VERSION from create.sh.

set -Eeuo pipefail
: "${SERVER_DIR:?}"
: "${MC_TYPE:?}"
: "${MC_VERSION:?}"

python3 - "$SERVER_DIR" "$MC_TYPE" "$MC_VERSION" <<'PY'
import json
import pathlib
import sys
import urllib.request

directory = pathlib.Path(sys.argv[1])
kind = sys.argv[2]
requested = sys.argv[3]

def get_json(url):
    request = urllib.request.Request(url, headers={"User-Agent": "HomeGameServerSetup/1.0"})
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.load(response)

def download(url, destination):
    request = urllib.request.Request(url, headers={"User-Agent": "HomeGameServerSetup/1.0"})
    with urllib.request.urlopen(request, timeout=60) as response, open(destination, "wb") as output:
        output.write(response.read())

manifest = get_json("https://piston-meta.mojang.com/mc/game/version_manifest_v2.json")
release = manifest["latest"]["release"] if requested == "latest" else requested

if kind in ("vanilla", "fabric", "forge"):
    versions = {entry["id"]: entry["url"] for entry in manifest["versions"]}
    if release not in versions:
        raise SystemExit(f"Minecraft version {release} was not found in Mojang's version manifest.")
else:
    versions = None

if kind == "vanilla":
    version_data = get_json(versions[release])
    jar_url = version_data["downloads"]["server"]["url"]
    download(jar_url, directory / "server.jar")

elif kind == "paper":
    # Paper's v2 API returns available builds and their downloadable server artifact.
    api = f"https://api.papermc.io/v2/projects/paper/versions/{release}/builds"
    try:
        data = get_json(api)
    except Exception as exc:
        raise SystemExit(f"Could not find Paper builds for Minecraft {release}: {exc}")
    builds = [b for b in data.get("builds", []) if b.get("channel") == "STABLE"]
    if not builds:
        builds = data.get("builds", [])
    if not builds:
        raise SystemExit(f"No Paper builds are available for Minecraft {release}.")
    build = max(builds, key=lambda b: b["build"])
    name = build["downloads"]["application"]["name"]
    url = f"https://api.papermc.io/v2/projects/paper/versions/{release}/builds/{build['build']}/downloads/{name}"
    download(url, directory / "server.jar")

elif kind == "purpur":
    url = f"https://api.purpurmc.org/v2/purpur/{release}/latest/download"
    download(url, directory / "server.jar")

elif kind == "fabric":
    loader_data = get_json(f"https://meta.fabricmc.net/v2/versions/loader/{release}")
    installer_data = get_json("https://meta.fabricmc.net/v2/versions/installer")
    if not loader_data or not installer_data:
        raise SystemExit("Fabric metadata did not return a loader or installer.")
    loader = loader_data[0]["loader"]["version"]
    installer = installer_data[0]["version"]
    url = f"https://meta.fabricmc.net/v2/versions/loader/{release}/{loader}/{installer}/server/jar"
    download(url, directory / "fabric-server-launch.jar")

elif kind == "forge":
    promotions = get_json("https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json")
    promo = promotions.get("promos", {})
    forge_version = promo.get(f"{release}-recommended") or promo.get(f"{release}-latest")
    if not forge_version:
        raise SystemExit(f"No Forge recommended/latest build is listed for Minecraft {release}.")
    full_version = f"{release}-{forge_version}"
    installer_name = f"forge-{full_version}-installer.jar"
    installer_url = f"https://maven.minecraftforge.net/net/minecraftforge/forge/{full_version}/{installer_name}"
    installer_path = directory / installer_name
    download(installer_url, installer_path)
    import subprocess
    subprocess.run(["java", "-jar", str(installer_path), "--installServer"], cwd=directory, check=True)
    installer_path.unlink(missing_ok=True)
    # Forge's generated launcher and EULA file live in this server directory.
    forge_run = directory / "run.sh"
    if not forge_run.exists():
        raise SystemExit("Forge installer completed but did not create run.sh.")
    forge_run.rename(directory / "run-forge.sh")

else:
    raise SystemExit(f"Unsupported Minecraft type: {kind}")

(directory / "eula.txt").write_text("# Set to true only after reading and agreeing to the Minecraft EULA.\neula=false\n")
print(f"Installed {kind} for Minecraft {release}.")
PY
