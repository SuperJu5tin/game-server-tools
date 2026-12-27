#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

fail=0
printf '== Bash syntax ==\n'
if bash -n "$ROOT/run.sh" "$ROOT/new-server.sh" "$ROOT/list-servers.sh" "$ROOT/lib"/*.sh "$ROOT/games"/*/*.sh "$ROOT/tests"/*.sh; then
    echo 'ok - bash syntax'
else
    fail=1
fi

printf '\n== Embedded Python syntax ==\n'
python3 - "$ROOT" <<'PY'
import ast
import sys
from pathlib import Path

root = Path(sys.argv[1])
for path in sorted(list(root.glob("*.sh")) + list(root.glob("lib/*.sh")) + list(root.glob("games/*/*.sh")) + list(root.glob("tests/*.sh"))):
    text = path.read_text(errors="replace")
    lines = text.splitlines()
    i = 0
    checked = 0
    while i < len(lines):
        if "<<'PY'" not in lines[i] and "<<PY" not in lines[i]:
            i += 1
            continue
        i += 1
        block = []
        while i < len(lines) and lines[i].strip() != "PY":
            block.append(lines[i])
            i += 1
        if i >= len(lines):
            raise SyntaxError(f"unterminated Python heredoc in {path}")
        try:
            ast.parse("\n".join(block), filename=f"{path}:embedded")
            checked += 1
        except SyntaxError as exc:
            raise SyntaxError(f"{path}: embedded Python: {exc}") from exc
        i += 1
    if checked:
        print(f"ok - {path.relative_to(root)} ({checked} heredoc(s))")
PY
if [[ $? -ne 0 ]]; then fail=1; fi

printf '\n== Shared helper tests ==\n'
bash "$ROOT/tests/test-common.sh" || fail=1

printf '\n== Game type tests ==\n'
bash "$ROOT/tests/test-games.sh" || fail=1

printf '\n== Manager regression tests ==\n'
bash "$ROOT/tests/test-manager.sh" || fail=1

printf '\n== Plugin manager tests ==\n'
python3 "$ROOT/tests/test-plugins.py" || fail=1

printf '\n== SFTP details tests ==\n'
bash "$ROOT/tests/test-sftp.sh" || fail=1

exit "$fail"
