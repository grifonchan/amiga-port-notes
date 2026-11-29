#!/bin/bash
# installa.sh: copia gli hook di questa cartella in ~/.claude/hooks e li registra in ~/.claude/settings.json
# (PreToolUse sul tool Bash). Si rilancia dopo ogni `git pull` che cambia gli hook; non duplica le voci.
set -e
H=$(cd "$(dirname "$0")" && pwd)
mkdir -p ~/.claude/hooks
cp "$H/no_pgrep_loop.sh" ~/.claude/hooks/
chmod +x ~/.claude/hooks/no_pgrep_loop.sh
python3 - <<'P'
import json, os
p = os.path.expanduser("~/.claude/settings.json")
d = json.load(open(p)) if os.path.exists(p) else {}
pre = d.setdefault("hooks", {}).setdefault("PreToolUse", [])
cmd = "~/.claude/hooks/no_pgrep_loop.sh"
if not any(h.get("command") == cmd for e in pre for h in e.get("hooks", [])):
    pre.append({"matcher": "Bash", "hooks": [{"type": "command", "command": cmd, "timeout": 10}]})
json.dump(d, open(p, "w"), indent=2, ensure_ascii=False)
print("hook registrato in", p)
P
