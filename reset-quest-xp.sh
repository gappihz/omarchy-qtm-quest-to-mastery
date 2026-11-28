#!/usr/bin/env bash
#
# quest-tracker-reset-xp — reset QTM: Quest To Mastery XP / level, with verification.
#
# Resetting your own XP does not require root; the state file is user-owned.
# But this command works BOTH as a plain command AND behind `sudo`, in which
# case it re-drops privileges back to the invoking user ($SUDO_USER) so it
# reaches *your* running shell and *your* state file — never root's.
#
# Usage:
#   quest-tracker-reset-xp            # reset XP + verify
#   quest-tracker-reset-xp reset      # same
#   quest-tracker-reset-xp verify     # only check XP is currently reset
#   sudo quest-tracker-reset-xp       # same, elevated then re-dropped to you
#   sudo quest-tracker-reset-xp verify
#
# Verification re-reads the persisted state and asserts:
#   level=1, totalXp=0, xpIntoLevel=0, xpToNext=100.
# Exit status 0 = verified reset; 1 = verification failed.
set -euo pipefail

PLUGIN_ID="qtm.quest-to-mastery"
MODE="${1:-reset}"

invoke_user="${SUDO_USER:-${USER:-$(id -un)}}"

# When invoked as root (e.g. `sudo ...`), re-exec as the real user so we reach
# their shell socket and their state file. Restore that user's runtime dir.
if [ "$(id -u)" -eq 0 ] && [ "$invoke_user" != "root" ]; then
  uid="$(id -u "$invoke_user")"
  home="$(getent passwd "$invoke_user" | cut -d: -f6)"
  exec sudo -u "$invoke_user" \
    env "XDG_RUNTIME_DIR=/run/user/${uid}" "HOME=${home}" \
    "$0" "$@"
fi

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/quest-tracker"
STATE="$STATE_DIR/state.json"

have_jq() { command -v jq >/dev/null 2>&1; }

verify() {
  if [ ! -f "$STATE" ]; then
    echo "verified: no state file at $STATE (XP is default level=1, totalXp=0)"
    return 0
  fi
  if ! have_jq; then
    echo "warning: jq not found; cannot machine-verify. Raw state:"
    cat "$STATE"
    return 1
  fi
  # multi-character state: verify the ACTIVE character (fall back to top-level v1 fields)
  if jq -e '(if .characters then (.activeCharacter as $a | (.characters[]|select(.id==$a))) else . end) | (.level==1) and (.totalXp==0) and (.xpIntoLevel==0) and ((.xpToNext//100)==100)' "$STATE" >/dev/null 2>&1; then
    echo "verified: XP reset on active character (level=1, totalXp=0, xpIntoLevel=0, xpToNext=100)"
    return 0
  fi
  echo "verification FAILED:" >&2
  jq -c 'if .characters then (.activeCharacter as $a | (.characters[]|select(.id==$a)))|{name,level,totalXp,xpIntoLevel,xpToNext} else {level,totalXp,xpIntoLevel,xpToNext} end' "$STATE" >&2 || cat "$STATE" >&2
  return 1
}

do_reset() {
  # Prefer the live shell so in-memory state and disk stay consistent.
  if omarchy-shell "$PLUGIN_ID" resetXp >/dev/null 2>&1; then
    sleep 0.3
  else
    # Shell not running: safe to edit the user-owned file directly.
    echo "note: omarchy-shell not reachable; editing state file directly" >&2
    mkdir -p "$STATE_DIR"
    if [ -f "$STATE" ]; then
      if have_jq; then
        tmp="$(mktemp)"
        jq '(.level=1) | (.totalXp=0) | (.xpIntoLevel=0) | (.xpToNext=100)
            | (.history=(((.history//[])|map(select(.type!="level-up")))+[{"type":"xp-reset","at":(now|todateiso8601)}]))' \
           "$STATE" > "$tmp" && mv "$tmp" "$STATE"
      else
        echo "error: jq required to edit existing state file" >&2; return 1
      fi
    fi
    sleep 0.1
  fi
  verify
}

case "$MODE" in
  verify|--verify|check) verify ;;
  reset|"") do_reset ;;
  *) echo "usage: $0 [reset|verify]" >&2; exit 2 ;;
esac
