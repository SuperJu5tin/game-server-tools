#!/usr/bin/env python3
import importlib.util
import json
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("plugin_manager", ROOT / "lib/plugin-manager.py")
plugin_manager = importlib.util.module_from_spec(spec)
spec.loader.exec_module(plugin_manager)

with tempfile.TemporaryDirectory() as temporary:
    directory = Path(temporary)
    manifest = directory / "plugins.json"
    target = directory / "plugins" / "Example.jar"
    target.parent.mkdir()
    target.write_bytes(b"old plugin")
    manifest.write_text(json.dumps({"plugins": [{
        "name": "Example",
        "provider": "modrinth",
        "project": "example",
        "file": "plugins/Example.jar",
        "loaders": ["paper"],
        "installed_version": "1.0.0"
    }]}))

    plugin_manager.latest = lambda item, minecraft_version, software: ("1.1.0", "https://example.invalid/plugin.jar")
    plugin_manager.download = lambda url, destination: destination.write_bytes(b"new plugin")

    discovered = directory / "plugins.discovery.json"
    plugin_manager.discover_manifest(directory, discovered)
    discovered_plugins = json.loads(discovered.read_text())["plugins"]
    assert len(discovered_plugins) == 1
    assert discovered_plugins[0]["name"] == "Example"

    sys.argv = ["plugin-manager.py", "check", str(directory), str(manifest), "1.21.4", "paper"]
    assert plugin_manager.main() == 0

    sys.argv = ["plugin-manager.py", "update", str(directory), str(manifest), "1.21.4", "paper"]
    assert plugin_manager.main() == 0
    assert target.read_bytes() == b"new plugin"
    saved = json.loads(manifest.read_text())["plugins"][0]
    assert saved["installed_version"] == "1.1.0"

print("ok - plugin manifest check and update")
