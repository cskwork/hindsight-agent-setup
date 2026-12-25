#!/usr/bin/env bash
# Hindsight shared memory for Claude Code, Codex, Hermes and Pi, without Docker.
# Safe to re-run. macOS (launchd) and Linux (systemd --user).
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
. "$HERE/lib/common.sh"

usage() {
  cat <<'EOT'
Usage: install.sh [--dry-run]

  --dry-run   Check this computer and print what would change. Changes nothing.
  --help      Show this text.

Options are environment variables, for example: HINDSIGHT_AGENTS="codex pi" ./install.sh
README.md has the full list.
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

MODEL="${HINDSIGHT_MODEL:-}"                    # empty = cheapest Codex model on your plan (luna > mini)
REASONING="${HINDSIGHT_REASONING:-low}"         # low | medium | high | xhigh
FALLBACK="${HINDSIGHT_FALLBACK_MODEL:-claude-haiku-4-5}"  # used via your Claude login while the Codex model is rate-limited; none = off
BANK="${HINDSIGHT_BANK:-}"                      # empty = keep the bank already configured, else "agents"
RETAIN_ACTIONS="${HINDSIGHT_RETAIN_ACTIONS:-}"  # 0 = never send commands and paths; empty = keep the current choice, else 1
PORT="${HINDSIGHT_PORT:-8888}"
UI_PORT="${HINDSIGHT_UI_PORT:-9999}"
UI="${HINDSIGHT_UI:-1}"                          # 1 = also run the web UI at login
AGENTS="${HINDSIGHT_AGENTS:-claude-code codex hermes pi}"
PI_PACKAGE="${HINDSIGHT_PI_PACKAGE:-git:github.com/cskwork/pi-hindsight-memory}"  # loads Hindsight's official Pi adapter

CODEX_HOME_DIR="$HOME_DIR/codex-home"            # separate ChatGPT login so token refreshes never log out your own Codex
API_URL="http://127.0.0.1:$PORT"
OS="$(uname -s)"

settings() { node "$HERE/lib/settings-cli.mjs" "$@"; }

# 1. Look at the computer. Nothing here changes anything ----------------------
PROBLEMS=()
problem() { PROBLEMS+=("$1"); }
is_port() { [[ "$1" =~ ^[1-9][0-9]{0,4}$ ]] && [ "$1" -le 65535 ]; }
wants()   { case " $AGENTS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

check_options() {
  local agent
  is_port "$PORT"    || problem "HINDSIGHT_PORT must be a port number, not '$PORT'"
  is_port "$UI_PORT" || problem "HINDSIGHT_UI_PORT must be a port number, not '$UI_PORT'"
  [ "$PORT" != "$UI_PORT" ] || problem "HINDSIGHT_PORT and HINDSIGHT_UI_PORT must differ"
  case "$UI" in 0|1) ;; *) problem "HINDSIGHT_UI must be 0 or 1, not '$UI'" ;; esac
  case "$RETAIN_ACTIONS" in ""|0|1) ;; *) problem "HINDSIGHT_RETAIN_ACTIONS must be 0 or 1, not '$RETAIN_ACTIONS'" ;; esac
  case "$REASONING" in
    low|medium|high|xhigh) ;;
    *) problem "HINDSIGHT_REASONING must be low, medium, high or xhigh, not '$REASONING'" ;;
  esac
  for agent in $AGENTS; do
    case "$agent" in
      claude-code|codex|hermes|pi) ;;
      *) problem "HINDSIGHT_AGENTS does not know '$agent'. Use claude-code, codex, hermes or pi" ;;
    esac
  done
}

check_tools() {
  case "$OS" in
    Darwin) ;;
    Linux) has systemctl || problem "systemd is required on Linux (systemctl was not found)" ;;
    *) problem "Unsupported OS: $OS (Windows: use install.ps1)" ;;
  esac
  has curl  || problem "curl is missing. Install it with your package manager"
  has uv    || problem "uv is missing. Install it: curl -LsSf https://astral.sh/uv/install.sh | sh"
  has codex || problem "The codex CLI is missing. Install it: npm i -g @openai/codex"
  if ! has node; then
    problem "Node.js 18 or newer is missing. Install it: https://nodejs.org"
    return 0
  fi
  node -e 'process.exit(parseInt(process.versions.node) >= 18 ? 0 : 1)' \
    || problem "Node.js 18 or newer is required, found $(node --version)"
  has npx || problem "npx is missing. It normally comes with Node.js"
}

find_agents() {
  local venv
  CODING=(); PI=0; HERMES_PYTHON=""; SKIPPED=""; USE_FALLBACK=0
  if wants claude-code; then
    if has claude; then CODING+=(claude-code); else SKIPPED="$SKIPPED claude-code"; fi
  fi
  if wants codex; then CODING+=(codex); fi
  if wants pi; then
    if has pi; then PI=1; else SKIPPED="$SKIPPED pi"; fi
  fi
  if wants hermes; then
    for venv in venv .venv; do
      if has hermes && [ -x "$HOME/.hermes/hermes-agent/$venv/bin/python" ]; then
        HERMES_PYTHON="$HOME/.hermes/hermes-agent/$venv/bin/python"
        break
      fi
    done
    [ -n "$HERMES_PYTHON" ] || SKIPPED="$SKIPPED hermes"
  fi
  if [ "$FALLBACK" != none ] && has claude; then USE_FALLBACK=1; fi
}

check_settings_files() {
  local broken file files=()
  has node || return 0
  if wants claude-code; then files+=("$HOME/.claude/settings.json" "$HOME/.claude.json"); fi
  if wants codex; then files+=("$HOME/.codex/hooks.json"); fi
  if wants pi; then files+=("$HOME/.pi/agent/settings.json"); fi
  if wants claude-code || wants codex || wants pi; then files+=("$CODING_CONFIG"); fi
  if wants hermes; then files+=("$HERMES_HINDSIGHT"); fi
  broken="$(settings check ${files[@]+"${files[@]}"})" || true
  while IFS= read -r file; do
    [ -z "$file" ] || problem "$(tilde "$file") is not valid JSON. Fix it first, or its settings could be lost"
  done <<< "$broken"
}

# check_port <port> <service label> <file> <text in the file when the port is already ours> <option>
check_port() {
  local code=0
  if ! has curl || ! is_port "$1"; then return 0; fi
  if [ -e "$(service_file "$2")" ] && grep -qF -- "$4" "$3" 2>/dev/null; then return 0; fi
  http -o /dev/null --max-time 3 "http://127.0.0.1:$1/" || code=$?
  [ "$code" = 7 ] || problem "Port $1 is already used by another program. Close it, or choose another port with $5"
}

inspect() {
  check_options
  check_tools
  find_agents
  check_settings_files
  check_port "$PORT" "$LABEL" "$HOME_DIR/server.env" "HINDSIGHT_API_PORT=$PORT" HINDSIGHT_PORT
  if [ "$UI" = 1 ]; then
    check_port "$UI_PORT" "$LABEL-ui" "$HOME_DIR/run-ui.sh" "-p $UI_PORT " HINDSIGHT_UI_PORT
  fi
}

pick_model() { settings pick-model "$CODEX_HOME_DIR/models_cache.json" "$HOME/.codex/models_cache.json"; }

# 2. Say what will happen -----------------------------------------------------
show_plan() {
  show_server_plan
  show_agent_plan
  show_sending_plan
  show_file_plan
}

show_server_plan() {
  local model="$MODEL"
  if [ -z "$model" ] && has node; then model="$(pick_model) (checked again after login)"; fi
  say "What this install sets up"
  note "Memory server   $API_URL, starts at login"
  if [ "$UI" = 1 ]; then note "Web UI          http://127.0.0.1:$UI_PORT, starts at login"
  else note "Web UI          off"; fi
  note "Memory model    ${model:-picked after login}"
  if [ "$USE_FALLBACK" = 1 ]; then note "Fallback model  $FALLBACK, only during Codex usage limits"; fi
  if [ -f "$CODEX_HOME_DIR/auth.json" ]; then note "ChatGPT login   found"
  else note "ChatGPT login   needed once, in the browser"; fi
}

show_agent_plan() {
  local agent provider
  say "Agents to connect"
  for agent in ${CODING[@]+"${CODING[@]}"}; do
    if [ "$agent" = codex ]; then note "Codex           hooks, MCP server, skills"
    else note "Claude Code     hooks, MCP server, skills"; fi
  done
  if [ "$PI" = 1 ]; then note "Pi              package $PI_PACKAGE"; fi
  if [ -n "$HERMES_PYTHON" ]; then
    provider="$(hermes_provider)"
    case "$provider" in
      ""|hindsight) note "Hermes          memory provider: hindsight" ;;
      *) note "Hermes          memory provider: $provider -> hindsight (uninstall undoes this)" ;;
    esac
  fi
  if [ -n "$SKIPPED" ]; then note "Not found       ${SKIPPED# }"; fi
  if has node && uses_coding_config; then
    note "Memory bank     $(coding_settings bank 2>/dev/null || echo unknown)"
  fi
}

uses_coding_config() { [ ${#CODING[@]} -gt 0 ] || [ "$PI" = 1 ]; }
coding_settings() { settings "$1" coding-agent "$CODING_CONFIG" "$API_URL" "$BANK" "$RETAIN_ACTIONS"; }

show_sending_plan() {
  local actions="sent too, with any password in them"
  if has node && uses_coding_config && [ "$(coding_settings actions 2>/dev/null)" = "left out" ]; then
    actions="left out for Claude Code, Codex and Pi"
  fi
  say "What is sent to make memories"
  note "To OpenAI       conversations with your agents, Git commit messages"
  note "Commands, paths $actions"
  if [ "$USE_FALLBACK" = 1 ]; then note "To Anthropic    the same, only during Codex usage limits"; fi
}

# Everything the install writes, one path per line. A folder ends with a slash.
planned_files() {
  local agent skill
  for agent in ${CODING[@]+"${CODING[@]}"}; do
    if [ "$agent" = claude-code ]; then printf '%s\n' "$HOME/.claude/settings.json" "$HOME/.claude.json"
    else printf '%s\n' "$HOME/.codex/hooks.json" "$HOME/.codex/config.toml"; fi
    for skill in hindsight-coding-agent hindsight-coding-agent-setup; do
      if [ "$agent" = claude-code ]; then printf '%s\n' "$HOME/.claude/skills/$skill/"
      else printf '%s\n' "$HOME/.agents/skills/$skill/"; fi
    done
  done
  if [ "$PI" = 1 ]; then
    printf '%s\n' "$HOME/.pi/agent/settings.json"
    case "$PI_PACKAGE" in
      git:*) printf '%s\n' "$HOME/.pi/agent/git/${PI_PACKAGE#git:}/" ;;
      npm:*) printf '%s\n' "$HOME/.pi/agent/npm/" ;;
    esac
  fi
  if [ -n "$HERMES_PYTHON" ]; then
    printf '%s\n' "$HERMES_CONFIG" "$HERMES_HINDSIGHT"
    if [ "$(hermes_provider)" != hindsight ]; then printf '%s\n' "$PREVIOUS_HERMES"; fi
  fi
  if uses_coding_config; then
    printf '%s\n' "$CODING_CONFIG" "$HOME_DIR/coding-agents/" "$HOME_DIR/coding-agents-logs/"
  fi
  printf '%s\n' "$HOME_DIR/server.env" "$HOME_DIR/run-server.sh"
  if [ "$UI" = 1 ]; then printf '%s\n' "$HOME_DIR/run-ui.sh"; fi
  printf '%s\n' "$CODEX_HOME_DIR/" "$HOME_DIR/logs/" "$BACKUP_LOG"
  if [ "${HINDSIGHT_BOOTSTRAP:-0}" = 1 ]; then printf '%s\n' "$HOME_DIR/setup/"; fi
  service_file "$LABEL"; echo
  if [ "$UI" = 1 ]; then service_file "$LABEL-ui"; echo; fi
  if [ -e "$POSTGRES_DIR" ]; then printf '%s\n' "$DATABASE/"; else printf '%s\n' "$POSTGRES_DIR/"; fi
}

# note_paths <path...>: one line per path, or "None".
note_paths() {
  local file
  [ $# -gt 0 ] || note "None"
  for file in "$@"; do note "$(tilde "$file")"; done
}

show_file_plan() {
  local file created=() changed=() replaced=()
  while IFS= read -r file; do
    if [ ! -e "$file" ]; then created+=("$file")
    elif is_agent_file "$file"; then changed+=("$file")
    else
      case "$file" in
        "$CODEX_HOME_DIR/"|"$DATABASE/"|"$BACKUP_LOG"|*logs/) ;;   # data of an earlier install, kept as it is
        *) replaced+=("$file") ;;
      esac
    fi
  done <<< "$(planned_files)"

  say "Your settings files that change (each is backed up first)"
  note_paths ${changed[@]+"${changed[@]}"}
  say "New files and folders"
  note_paths ${created[@]+"${created[@]}"}
  if [ ${#replaced[@]} -gt 0 ]; then
    say "Files of an earlier install that are replaced"
    note_paths "${replaced[@]}"
  fi
  say "Programs installed or updated"
  note "uv              hindsight-api, which downloads its models at the first start"
  if [ "$UI" = 1 ]; then note "npm             @vectorize-io/hindsight-control-plane"; fi
  if [ -n "$HERMES_PYTHON" ]; then note "Hermes          hindsight-client in the Python that Hermes uses"; fi
}

report_problems() {
  [ ${#PROBLEMS[@]} -gt 0 ] || return 0
  printf '\nNothing was changed. Fix this first:\n' >&2
  printf '   - %s\n' "${PROBLEMS[@]}" >&2
  exit 1
}

# 3. Install ------------------------------------------------------------------
explain_failure() {
  local code=$?
  [ "$code" -ne 0 ] || return 0
  printf '\nThe install stopped before it finished. Fix the error and run it again, or undo it:\n' >&2
  printf '   %s\n' "$(tilde "$HERE/uninstall.sh")" >&2
  if [ -n "${BACKUP_STAMP:-}" ]; then
    printf 'Settings from before this run:\n   %s %s\n' "$(tilde "$HERE/restore.sh")" "$BACKUP_STAMP" >&2
  fi
}

install_server() {
  say "Installing hindsight-api (uv tool)"
  uv tool install --upgrade hindsight-api >/dev/null
  SERVER_BIN="$(uv tool dir --bin)/hindsight-api"
  [ -x "$SERVER_BIN" ] || fail "hindsight-api not found at $SERVER_BIN"
}

login_server() {
  mkdir -p "$HOME_DIR/logs" "$CODEX_HOME_DIR"
  chmod 700 "$CODEX_HOME_DIR"
  if CODEX_HOME="$CODEX_HOME_DIR" codex login status >/dev/null 2>&1; then return 0; fi
  say "The memory server needs its own ChatGPT login (one time)"
  if ( : </dev/tty ) 2>/dev/null; then          # works under `curl | bash` too
    CODEX_HOME="$CODEX_HOME_DIR" codex login </dev/tty
  else
    fail "No terminal. Run this yourself, then run the install again:  CODEX_HOME=\"$CODEX_HOME_DIR\" codex login"
  fi
}

# env_line <name> <value>: a line bash can source whatever the value holds.
env_line() { printf "%s='%s'\n" "$1" "$(printf '%s' "$2" | sed "s/'/'\\\\''/g")"; }

write_server_config() {
  say "Writing server config ($MODEL, reasoning=$REASONING)"
  {
    echo "HINDSIGHT_API_HOST=127.0.0.1"
    echo "HINDSIGHT_API_PORT=$PORT"
    echo "HINDSIGHT_API_LLM_PROVIDER=openai-codex"
    env_line HINDSIGHT_API_LLM_MODEL "$MODEL"
    echo "HINDSIGHT_API_LLM_REASONING_EFFORT=$REASONING"
    env_line CODEX_HOME "$CODEX_HOME_DIR"
    # Every call tries the Codex model first, so memory returns to it as soon as its quota resets.
    # MAX_THINKING_TOKENS=0 turns off extended thinking in the claude CLI the fallback spawns.
    if [ "$USE_FALLBACK" = 1 ]; then
      env_line HINDSIGHT_API_LLM_STRATEGY '{"mode":"failover"}'
      echo "HINDSIGHT_API_LLM_1_PROVIDER=claude-code"
      env_line HINDSIGHT_API_LLM_1_MODEL "$FALLBACK"
      echo "MAX_THINKING_TOKENS=0"
    fi
  } > "$HOME_DIR/server.env"

  cat > "$HOME_DIR/run-server.sh" <<EOF
#!/usr/bin/env bash
set -a; . "$HOME_DIR/server.env"; set +a
exec "$SERVER_BIN"
EOF
  chmod +x "$HOME_DIR/run-server.sh"
}

install_ui() {
  local log="$HOME_DIR/logs/install-ui.log" bin
  say "Installing web UI (@vectorize-io/hindsight-control-plane)"
  if ! npm install -g @vectorize-io/hindsight-control-plane >"$log" 2>&1; then
    tail -n 5 "$log" >&2
    fail "The web UI could not be installed. Log: $(tilde "$log"). To install without it, set HINDSIGHT_UI=0"
  fi
  bin="$(npm prefix -g)/bin/hindsight-control-plane"
  [ -x "$bin" ] || fail "hindsight-control-plane not found at $bin"
  cat > "$HOME_DIR/run-ui.sh" <<EOF
#!/usr/bin/env bash
export PATH="$(dirname "$(command -v node)"):\$PATH"
exec "$bin" -H 127.0.0.1 -p $UI_PORT -a $API_URL
EOF
  chmod +x "$HOME_DIR/run-ui.sh"
}

xml() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

# start_service <label> <script> <log>
start_service() {
  local file name
  file="$(service_file "$1")"
  mkdir -p "$(dirname "$file")"
  if [ "$OS" = Darwin ]; then
    stop_service "$1" || fail "The running service $1 did not stop. Try again in a minute"
    cat > "$file" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$1</string>
  <key>ProgramArguments</key><array><string>$(xml "$2")</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$(xml "$3")</string>
  <key>StandardErrorPath</key><string>$(xml "$3")</string>
</dict></plist>
EOF
    launchctl bootstrap "gui/$(id -u)" "$file" || fail "launchctl bootstrap failed for $1"
  else
    name="$(basename "$file")"
    cat > "$file" <<EOF
[Unit]
Description=$1
[Service]
ExecStart="$2"
Restart=always
StandardOutput=append:$3
StandardError=append:$3
[Install]
WantedBy=default.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable "$name" >/dev/null
    systemctl --user restart "$name"
  fi
}

start_services() {
  say "Registering auto-start services"
  start_service "$LABEL" "$HOME_DIR/run-server.sh" "$HOME_DIR/logs/server.log"
  if [ "$UI" = 1 ]; then
    start_service "$LABEL-ui" "$HOME_DIR/run-ui.sh" "$HOME_DIR/logs/ui.log"
  else
    stop_service "$LABEL-ui" || note "The web UI from an earlier install could not be stopped"
  fi
}

wait_for_server() {
  say "Waiting for the server (first start downloads local embedding models)"
  for _ in $(seq 1 180); do
    if http -f "$API_URL/health" >/dev/null; then return 0; fi
    sleep 2
  done
  fail "The server did not start. An unavailable model ($MODEL) also stops it. Log: $(tilde "$HOME_DIR/logs/server.log")"
}

connect_agents() {
  # Before the hooks exist, so that the first conversation already follows these settings.
  # The upstream installer keeps what it finds in this file.
  if uses_coding_config; then USED_BANK="$(coding_settings merge)"; fi
  if [ ${#CODING[@]} -gt 0 ]; then
    say "Connecting: ${CODING[*]}"
    npx -y @vectorize-io/hindsight-coding-agents install "${CODING[@]}" --server self-hosted --api-url "$API_URL"
  fi
  if [ "$PI" = 1 ]; then connect_pi; fi
  if [ -n "$HERMES_PYTHON" ]; then connect_hermes; fi
  if [ -n "$SKIPPED" ]; then note "Not found, skipped: ${SKIPPED# }"; fi
}

# Pi loads the adapter through a Pi package rather than an absolute path in its
# settings.json, so a settings file kept in git stays portable across machines.
connect_pi() {
  say "Connecting: pi"
  # Stage the runtime (dist/pi.js) when no Claude Code / Codex install above did.
  [ -f "$HOME_DIR/coding-agents/dist/pi.js" ] || npx -y @vectorize-io/hindsight-coding-agents update
  pi install "$PI_PACKAGE" </dev/null >/dev/null || fail "pi install $PI_PACKAGE failed"
  note "$PI_PACKAGE installed"
}

connect_hermes() {
  local previous bank
  say "Connecting: hermes"
  uv pip install --quiet --python "$HERMES_PYTHON" "hindsight-client>=0.6.1"
  previous="$(hermes_provider)"
  if [ "$previous" != hindsight ]; then printf '%s\n' "$previous" > "$PREVIOUS_HERMES"; fi
  bank="$(settings merge hermes "$HERMES_HINDSIGHT" "$API_URL" "$BANK")"
  USED_BANK="${USED_BANK:-$bank}"
  hermes config set memory.provider hindsight >/dev/null
}

# Stores one sentence and asks for it back. The model decides what is worth remembering: a realistic
# preference is extracted reliably, an obviously synthetic sentence is sometimes skipped, so retry.
smoke_test() {
  local bank url recalled=0
  bank="install-check-$(date +%s)"
  url="$API_URL/v1/default/banks/$bank"
  say "Smoke test: retain + recall through $MODEL"
  for _ in 1 2 3; do
    http -f -X POST "$url/memories" -H 'Content-Type: application/json' \
      -d '{"items":[{"content":"Dana, the backend lead, said she always prefers PostgreSQL over MySQL for new services."}],"async":false}' >/dev/null \
      || fail "Saving a memory failed: the login or the model $MODEL is not usable. Try another with HINDSIGHT_MODEL=<model>. Log: $(tilde "$HOME_DIR/logs/server.log")"
    if http -f -X POST "$url/memories/recall" -H 'Content-Type: application/json' \
         -d '{"query":"Which database does Dana prefer?","types":null}' | grep -i postgres >/dev/null; then
      recalled=1
      break
    fi
  done
  http -f -X DELETE "$url" >/dev/null || true
  [ "$recalled" = 1 ] || fail "The stored fact did not come back. Log: $(tilde "$HOME_DIR/logs/server.log")"
}

inspect
show_plan
report_problems
if [ "$DRY_RUN" = 1 ]; then
  say "Dry run finished. Nothing was changed."
  exit 0
fi

trap explain_failure EXIT
say "Backing up settings"
backup_all "before install"
login_server       # first, because it is the only step that needs a person
install_server
if [ -z "$MODEL" ]; then MODEL="$(pick_model)"; fi
write_server_config
if [ "$UI" = 1 ]; then install_ui; fi
start_services
wait_for_server
USED_BANK=""
connect_agents
smoke_test

say "Done. Server: $API_URL  bank: ${USED_BANK:-agents}  model: $MODEL ($REASONING)"
if [ "$USE_FALLBACK" = 1 ]; then note "Fallback: $FALLBACK while $MODEL is rate-limited"; fi
if [ "$UI" = 1 ]; then note "Web UI: http://127.0.0.1:$UI_PORT"; fi
note "Start a NEW Claude Code / Codex / Pi session (and restart the Hermes gateway if it runs as a service)."
