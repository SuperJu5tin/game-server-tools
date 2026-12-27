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

    requested_targets = []
    plugin_manager.latest = lambda item, minecraft_version, software: (requested_targets.append((minecraft_version, software)) or ("1.1.0", "https://example.invalid/plugin.jar"))
    plugin_manager.download = lambda url, destination: destination.write_bytes(b"new plugin")

    discovered = directory / "plugins.discovery.json"
    plugin_manager.discover_manifest(directory, discovered)
    discovered_plugins = json.loads(discovered.read_text())["plugins"]
    assert len(discovered_plugins) == 1
    assert discovered_plugins[0]["name"] == "Example"

    sys.argv = ["plugin-manager.py", "check", str(directory), str(manifest), "1.21.4", "paper"]
    assert plugin_manager.main() == 0
    assert requested_targets == [("1.21.4", "paper")]

    plan_path = directory / "plugins.update-draft.json"
    plan = plugin_manager.create_update_plan(directory, manifest, "1.21.4", "paper", plan_path)
    assert plan_path.exists()
    assert plan["minecraft_version"] == "1.21.4"
    assert plan["updates"][0]["available"] == "1.1.0"
    plugin_manager.latest = lambda item, minecraft_version, software: (_ for _ in ()).throw(AssertionError("apply must use reviewed draft"))
    plugin_manager.apply_update_plan(directory, manifest, plan_path, "1.21.4", "paper")
    assert target.read_bytes() == b"new plugin"
    saved = json.loads(manifest.read_text())["plugins"][0]
    assert saved["installed_version"] == "1.1.0"

    try:
        plugin_manager.validate_update_plan(directory, manifest, plan_path, "1.20.1", "paper")
    except SystemExit as error:
        assert "different Minecraft version" in str(error)
    else:
        raise AssertionError("draft should reject a different Minecraft version")

print("ok - plugin manifest check and reviewed update draft")
