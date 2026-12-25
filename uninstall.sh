#!/usr/bin/env bash
# Disconnects the agents and stops the Hindsight server. Memories and the server login are kept,
# unless --delete-data asks for them to be deleted too.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"

usage() {
  cat <<'EOT'
Usage: uninstall.sh [--delete-data] [--dry-run]

  --delete-data   Also delete every memory, the server's ChatGPT login, settings and logs.
                  This cannot be undone.
  --dry-run       Print what would be removed. Changes nothing.
  --help          Show this text.
EOT
}

DELETE_DATA=0
read_dry_run
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --delete-data) DELETE_DATA=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "Unknown option: $1" ;;
  esac
  shift
done

pi_packages() {
  # `pi list` creates its settings folder, which a dry run must not do.
  if ! has pi || [ ! -e "$HOME/.pi/agent" ]; then return 0; fi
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
  if [ "$DELETE_DATA" = 1 ]; then
    say "What is deleted for good"
    note "Your memories        $(tilde "$DATABASE")"
    note "ChatGPT login        $(tilde "$HOME_DIR/codex-home") (the memory server's own, not yours)"
    note "Settings and logs    $(tilde "$HOME_DIR")"
  fi
  say "What stays"
  if [ "$DELETE_DATA" = 0 ]; then
    note "Your memories        $(tilde "$DATABASE")"
    note "Login and settings   $(tilde "$HOME_DIR")"
  fi
  note "Settings backups     next to each file, as *.$BACKUP_MARK-* and *.hindsight-backup"
  note "Your other hooks, MCP servers and settings"
  if [ "$DELETE_DATA" = 1 ]; then
    note "Text already sent to OpenAI or Anthropic. Their own rules apply to it"
  else
    note "To delete the memories and the login too, add --delete-data"
  fi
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

# The server stops its database when it ends, but a server that was killed leaves it running.
database_pid() {
  local pid
  pid="$(head -n 1 "$DATABASE/data/postmaster.pid" 2>/dev/null)" || return 0
  if ps -p "$pid" -o comm= 2>/dev/null | grep -q postgres; then printf '%s' "$pid"; fi
}

stop_database() {
  local pid
  pid="$(database_pid)"
  [ -n "$pid" ] || return 0
  kill -INT "$pid" || return 1
  for _ in $(seq 1 20); do
    [ -n "$(database_pid)" ] || return 0
    sleep 0.5
  done
  return 1
}

# Deletes only what this installer and the tools it calls made. Anything else in these folders stays.
delete_data() {
  local name
  stop_database || { note "The database is still running"; return 1; }
  rm -rf "$DATABASE" || return 1
  # The PostgreSQL programs serve every database in ~/.pg0, so they go only after the last one.
  if rmdir "$POSTGRES_DIR/instances" 2>/dev/null; then
    rm -rf "$POSTGRES_DIR/installation"
    rmdir "$POSTGRES_DIR" 2>/dev/null || true
  fi
  for name in codex-home server.env run-server.sh run-ui.sh logs coding-agent.json coding-agents \
    coding-agents-logs backups.log hermes-previous-provider setup; do
    rm -rf "${HOME_DIR:?}/$name" "$HOME_DIR/$name.$BACKUP_MARK"-* "$HOME_DIR/$name.hindsight-backup" || return 1
  done
  rmdir "$HOME_DIR" 2>/dev/null || true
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

# Only after everything is disconnected: the agents' hooks run programs from ~/.hindsight.
if [ "$DELETE_DATA" = 1 ]; then
  if [ ${#FAILED[@]} -gt 0 ]; then
    FAILED+=("Memories and login, kept until the rest is removed")
  else
    say "Deleting memories, login, settings and logs"
    try "Memories and login" delete_data
  fi
fi

if [ ${#FAILED[@]} -gt 0 ]; then
  printf '\nNot removed:\n' >&2
  printf '   - %s\n' "${FAILED[@]}" >&2
  fail "Fix the message above and run this again. It is safe to repeat."
fi

if [ "$DELETE_DATA" = 1 ]; then
  say "Stopped, disconnected and deleted. Your memories are gone from this computer."
  if [ -e "$HOME_DIR" ]; then
    note "Kept in $(tilde "$HOME_DIR"), because this installer did not make it:"
    for file in "$HOME_DIR"/* "$HOME_DIR"/.[!.]*; do [ ! -e "$file" ] || note "  $(tilde "$file")"; done
  fi
else
  say "Stopped and disconnected. Your memories are kept in $(tilde "$DATABASE")."
  note "Delete them and the server login too (cannot be undone):"
  note "  $(tilde "$HERE/uninstall.sh") --delete-data"
fi
note "Remove the programs too:"
note "  uv tool uninstall hindsight-api"
note "  npm uninstall -g @vectorize-io/hindsight-control-plane"
