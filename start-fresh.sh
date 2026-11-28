#!/usr/bin/env bash
#
# quest-tracker-start-fresh — delete ALL quests + history and reset XP/level
# to a clean start, with verification.
#
# Starting fresh edits your own user-owned state; root is NOT required. But this
# works BOTH as a plain command AND behind `sudo`, re-dropping privileges back
# to the invoking user ($SUDO_USER) so it reaches *your* shell + state file.
#
# Usage:
#   quest-tracker-start-fresh            # reset + verify
#   quest-tracker-start-fresh verify     # only check currently empty+fresh
#   sudo quest-tracker-start-fresh       # elevated then re-dropped to you
#   sudo quest-tracker-start-fresh verify
set -euo pipefail

PLUGIN_ID="qtm.quest-to-mastery"
MODE="${1:-reset}"
invoke_user="${SUDO_USER:-${USER:-$(id -un)}}"

if [ "$(id -u)" -eq 0 ] && [ "$invoke_user" != "root" ]; then
  uid="$(id -u "$invoke_user")"; home="$(getent passwd "$invoke_user" | cut -d: -f6)"
  exec sudo -u "$invoke_user" env "XDG_RUNTIME_DIR=/run/user/${uid}" "HOME=${home}" "$0" "$@"
fi

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/quest-tracker"
STATE="$STATE_DIR/state.json"

verify() {
  if [ ! -f "$STATE" ]; then echo "verified: no state file (fresh)"; return 0; fi
  if jq -e '(if .characters then (.activeCharacter as $a | (.characters[]|select(.id==$a))) else . end) | ((.quests|length)==0) and (.level==1) and (.totalXp==0) and (.xpIntoLevel==0) and ((.xpToNext//100)==100)' "$STATE" >/dev/null 2>&1; then
    echo "verified: active character empty + XP reset (level=1, totalXp=0, xpToNext=100)"; return 0
  fi
  echo "verification FAILED:" >&2; jq -c 'if .characters then (.activeCharacter as $a | (.characters[]|select(.id==$a)))|{name,quests:(.quests|length),level,totalXp,xpIntoLevel,xpToNext} else {quests:(.quests|length),level,totalXp,xpIntoLevel,xpToNext} end' "$STATE" >&2 || cat "$STATE" >&2; return 1
}

do_reset() {
  if omarchy-shell "$PLUGIN_ID" startFresh >/dev/null 2>&1; then sleep 0.3
  else
    echo "note: omarchy-shell not reachable; writing fresh state" >&2
    mkdir -p "$STATE_DIR"
    cat > "$STATE" <<'EOF'
{ "version": 2, "activeCharacter": "c1", "characters": [ { "id": "c1", "name": "Character", "level": 1, "totalXp": 0, "xpIntoLevel": 0, "xpToNext": 100, "quests": [], "history": [], "completed": [] } ] }
EOF
    sleep 0.1
  fi
  verify
}

case "$MODE" in
  verify|--verify|check) verify ;;
  reset|"") do_reset ;;
  *) echo "usage: $0 [reset|verify]" >&2; exit 2 ;;
esac
