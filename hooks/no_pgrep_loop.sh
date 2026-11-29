#!/bin/bash
# PreToolUse (Bash): blocca i cicli d'attesa con pgrep -f / pkill -f: il testo cercato compare anche nella riga di
# comando della shell che esegue il ciclo, quindi pgrep trova sempre la shell stessa e il ciclo non finisce mai.
cmd=$(jq -r '.tool_input.command // ""')
if printf '%s' "$cmd" | grep -Eq '\b(until|while)\b' && printf '%s' "$cmd" | grep -Eq '\bp(grep|kill)\b[^|;&]*[[:space:]]-[a-zA-Z]*f'; then
  jq -n '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:"Ciclo di attesa con pgrep -f/pkill -f bloccato: il testo cercato compare anche nella riga di comando di questa shell, quindi pgrep trova sempre la shell stessa e il ciclo non finisce mai (shell appese per ore). Usa invece: run_in_background e aspetta la notifica di fine; oppure `while kill -0 PID 2>/dev/null; do sleep 5; done` su un pid salvato; oppure pgrep -x sul nome esatto del programma."}}'
fi
exit 0
