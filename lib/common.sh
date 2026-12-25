# Shared by install.sh, uninstall.sh and restore.sh. Sourced, never run.
# shellcheck shell=bash disable=SC2034

HOME_DIR="$HOME/.hindsight"
LABEL="io.vectorize.hindsight"
BACKUP_MARK="bak-hindsight"
BACKUP_LOG="$HOME_DIR/backups.log"
PREVIOUS_HERMES="$HOME_DIR/hermes-previous-provider"
HERMES_CONFIG="$HOME/.hermes/config.yaml"
CODING_CONFIG="$HOME_DIR/coding-agent.json"
HERMES_HINDSIGHT="$HOME/.hermes/hindsight/config.json"
POSTGRES_DIR="$HOME/.pg0"
DATABASE="$POSTGRES_DIR/instances/hindsight"

# Every settings file the installer, or a tool it calls, can change.
AGENT_FILES=(
  "$HOME/.claude/settings.json"
  "$HOME/.claude.json"
  "$HOME/.codex/config.toml"
  "$HOME/.codex/hooks.json"
  "$HOME/.pi/agent/settings.json"
  "$HERMES_CONFIG"
  "$HERMES_HINDSIGHT"
  "$CODING_CONFIG"
  "$HOME_DIR/server.env"
)

say()  { printf '\n==> %s\n' "$*"; }
note() { printf '   %s\n' "$*"; }
fail() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
has()  { command -v "$1" >/dev/null 2>&1; }

# read_dry_run: sets DRY_RUN from HINDSIGHT_DRY_RUN. A typo must never turn a preview into a real run.
read_dry_run() {
  case "${HINDSIGHT_DRY_RUN:-0}" in
    0|1) DRY_RUN="${HINDSIGHT_DRY_RUN:-0}" ;;
    *) fail "HINDSIGHT_DRY_RUN must be 0 or 1, not '$HINDSIGHT_DRY_RUN'. Nothing was changed." ;;
  esac
}

# tilde <path>: the path as a person writes it, with ~ for the home folder.
# shellcheck disable=SC2088
tilde() { case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '%s' "$1" ;; esac; }

# Local requests must not go through a proxy the user has set for the internet.
http() { curl -s --noproxy '*' "$@"; }

# is_agent_file <path>: whether it is one of the settings files that get a backup.
is_agent_file() {
  local file
  for file in "${AGENT_FILES[@]}"; do [ "$file" != "$1" ] || return 0; done
  return 1
}

# backups_of <stamp>: the original paths that have a copy with this stamp.
backups_of() {
  local file
  for file in "${AGENT_FILES[@]}"; do
    [ ! -e "$file.$BACKUP_MARK-$1" ] || printf '%s\n' "$file"
  done
}

# backup_all <reason>: copies every existing settings file to <file>.bak-hindsight-<stamp>.
backup_all() {
  local file stamp
  stamp="$(date +%Y%m%d%H%M%S)"
  while [ -n "$(backups_of "$stamp")" ]; do sleep 1; stamp="$(date +%Y%m%d%H%M%S)"; done
  for file in "${AGENT_FILES[@]}"; do
    [ -e "$file" ] || continue
    cp -p "$file" "$file.$BACKUP_MARK-$stamp" || fail "Could not back up $(tilde "$file"). No settings were changed."
  done
  if [ -z "$(backups_of "$stamp")" ]; then note "No settings files exist yet, so there is nothing to back up"; return 0; fi
  BACKUP_STAMP="$stamp"
  mkdir -p "$HOME_DIR"
  printf '%s %s\n' "$stamp" "$1" >> "$BACKUP_LOG"
  note "Saved next to each file as *.$BACKUP_MARK-$stamp"
}

# hermes_provider: Hermes' active memory provider, read without starting Hermes.
hermes_provider() {
  [ -f "$HERMES_CONFIG" ] || return 0
  awk '
    /^[^[:space:]#]/ { inside = ($1 == "memory:") }
    inside && /^[[:space:]]+provider:/ {
      sub(/^[[:space:]]+provider:[[:space:]]*/, ""); sub(/[[:space:]]*#.*$/, ""); gsub(/["\047[:space:]]/, "")
      print; exit
    }' "$HERMES_CONFIG"
}

# service_file <label>: where the auto-start entry lives.
service_file() {
  case "$(uname -s)" in
    Darwin) printf '%s' "$HOME/Library/LaunchAgents/$1.plist" ;;
    *)      printf '%s' "$HOME/.config/systemd/user/${1##*.}.service" ;;
  esac
}

# stop_service <label>: stops the service and removes its auto-start entry.
stop_service() {
  local file
  file="$(service_file "$1")"
  if [ "$(uname -s)" = Darwin ]; then
    launchctl bootout "gui/$(id -u)/$1" 2>/dev/null || true
    # bootout is asynchronous; bootstrapping before it finishes fails with an I/O error
    for _ in $(seq 1 20); do
      launchctl print "gui/$(id -u)/$1" >/dev/null 2>&1 || break
      sleep 0.5
    done
    if launchctl print "gui/$(id -u)/$1" >/dev/null 2>&1; then return 1; fi
    rm -f "$file"
  elif [ -e "$file" ]; then
    systemctl --user disable --now "$(basename "$file")" >/dev/null 2>&1 || return 1
    rm -f "$file"
    systemctl --user daemon-reload
  fi
}
