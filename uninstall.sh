#!/usr/bin/env bash
# Disconnects the agents and stops the Hindsight server. Memories and the server login are kept.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"

usage() {
  cat <<'EOT'
Usage: uninstall.sh [--dry-run]

  --dry-run   Print what would be removed. Changes nothing.
  --help      Show this text.
EOT
}

read_dry_run
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "Unknown option: $1" ;;
  esac
  shift
done

pi_packages() {
  has pi || return 0
  pi list 2>/dev/null | grep -Eo '(git|npm):[^[:space:]]*pi-hindsight-memory[^[:space:]]*' | sort -u || true
}

show_plan() {
  local package
  say "What this uninstall removes"
  note "Claude Code, Codex   Hindsight hooks, MCP server, skills"
  for package in $PI_PACKAGES; do note "Pi                   package $package"; done
  if [ "$PROVIDER" = hindsight ]; then
    note "Hermes               memory provider: hindsight -> ${PREVIOUS:-built-in memory only}"
  fi
  note "Auto-start           memory server and web UI"
  say "What stays"
  note "Your memories        ~/.pg0"
  note "Login and settings   $(tilde "$HOME_DIR")"
  note "Your other hooks, MCP servers and settings"
}

FAILED=()
# try <name> <command...>: keeps going after a failure and remembers it.
try() {
  local name="$1"
  shift
  if "$@"; then note "$name: done"; else FAILED+=("$name"); fi
}

disconnect_coding_agents() {
  npx -y @vectorize-io/hindsight-coding-agents uninstall claude-code codex
}

disconnect_hermes() {
  if [ -n "$PREVIOUS" ]; then
    hermes config set memory.provider "$PREVIOUS" >/dev/null || return 1
  else
    hermes memory off >/dev/null || return 1
  fi
  rm -f "$PREVIOUS_HERMES"
}

PROVIDER="$(hermes_provider)"
PREVIOUS="$(cat "$PREVIOUS_HERMES" 2>/dev/null || true)"
PI_PACKAGES="$(pi_packages)"
show_plan
if [ "$DRY_RUN" = 1 ]; then
  say "Dry run finished. Nothing was changed."
  exit 0
fi

say "Backing up settings"
backup_all "before uninstall"

say "Disconnecting agents"
try "Claude Code and Codex" disconnect_coding_agents
for package in $PI_PACKAGES; do try "Pi" pi remove "$package"; done
if [ "$PROVIDER" = hindsight ]; then try "Hermes" disconnect_hermes; fi

say "Stopping services"
try "Memory server" stop_service "$LABEL"
try "Web UI" stop_service "$LABEL-ui"

if [ ${#FAILED[@]} -gt 0 ]; then
  printf '\nNot removed:\n' >&2
  printf '   - %s\n' "${FAILED[@]}" >&2
  fail "Fix the message above and run this again. It is safe to repeat."
fi

say "Stopped and disconnected. Your memories are kept in ~/.pg0."
note "Remove the programs too:"
note "  uv tool uninstall hindsight-api"
note "  npm uninstall -g @vectorize-io/hindsight-control-plane"
note "Delete every memory (cannot be undone):"
note "  rm -r ~/.pg0/instances/hindsight"
