# hindsight-agent-setup

**One shared long-term memory for Claude Code, Codex, Hermes and Pi** — powered by
[Hindsight](https://github.com/vectorize-io/hindsight). No Docker, no API key: memory is processed
with your ChatGPT plan through Codex. macOS and Windows (beta), Linux too.

Claude Code·Codex·Hermes·Pi가 하나의 장기 기억을 함께 쓰게 해 줍니다. Docker와 API 키 없이 ChatGPT 구독만 사용합니다.

🌐 Landing page: https://cskwork.github.io/hindsight-agent-setup/

> Unofficial community installer. Hindsight is made by [Vectorize](https://vectorize.io); this repo only
> wires it up.

## Quick start: let your agent do it

Paste this into Claude Code, Codex, Hermes or Pi:

```text
Set up shared memory for my coding agents: https://github.com/cskwork/hindsight-agent-setup
```

The agent reads [AGENTS.md](AGENTS.md), checks your machine, asks before changing anything,
and verifies the result. You will be asked to log in to ChatGPT once in the browser.

## Or run it yourself

Requirements: [`uv`](https://docs.astral.sh/uv/), Node.js 18+, [Codex CLI](https://github.com/openai/codex)
(`npm i -g @openai/codex`), and a ChatGPT plan that includes Codex.

**macOS / Linux**

```bash
# 1. See what would change on this computer. Installs nothing
curl -fsSL https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.sh | bash -s -- --dry-run
# 2. Install. The first time, a browser opens for a ChatGPT login that only the memory server uses
curl -fsSL https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.sh | bash
```

**Windows (PowerShell, x64, beta)**

```powershell
# 1. See what would change on this computer. Installs nothing
$env:HINDSIGHT_DRY_RUN='1'; irm https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.ps1 | iex; Remove-Item Env:HINDSIGHT_DRY_RUN
# 2. Install. The first time, a browser opens for a ChatGPT login that only the memory server uses
irm https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.ps1 | iex
```

The install worked when it ends with `Done. Server: ...`. Then start new agent sessions. Open the memory web UI at
http://127.0.0.1:9999.

For first-prompt page search and opt-in Git project memory, use the [portable settings](settings/README.md).

## What gets installed

| Part | Setup |
|------|-------|
| Memory server | `hindsight-api` via `uv`, on `127.0.0.1:8888`, embedded PostgreSQL in `~/.pg0` |
| Web UI | `@vectorize-io/hindsight-control-plane` on `127.0.0.1:9999` |
| Auto-start | At login, restarted if it stops: launchd (macOS), Scheduled Task (Windows), systemd `--user` (Linux) |
| Memory model | Your ChatGPT plan via the `openai-codex` provider. Picks the cheapest available (newest `*-luna`, else `*-mini`), reasoning `low` |
| Fallback model | If Claude Code is installed: `claude-haiku-4-5` through your Claude login, with thinking off, used only while the Codex model hits its usage limit. Every call tries the Codex model first, so memory switches back by itself once the limit resets |
| Login | A separate Codex login in `~/.hindsight/codex-home`, so the server's token refresh never logs you out of your own Codex |
| Claude Code, Codex | Official [`@vectorize-io/hindsight-coding-agents`](https://www.npmjs.com/package/@vectorize-io/hindsight-coding-agents) hooks + MCP server |
| Hermes | Hindsight memory provider (`local_external` mode). Hermes uses one provider at a time: the previous one is remembered and comes back on uninstall. Skipped if Hermes is not installed |
| Pi | [`pi-hindsight-memory`](https://github.com/cskwork/pi-hindsight-memory) Pi package, which loads the official adapter (`dist/pi.js`): recall before each turn, save after it, `hindsight_*` tools. Skipped if `pi` is not on PATH |
| Memory bank | Every agent shares one bank, `agents`, unless you already configured another bank or one bank per project |

## What is sent to a model provider

The database stays on your machine, but making memories sends text to OpenAI (through your ChatGPT plan), and to
Anthropic (through your Claude plan) while the fallback is in use:

- your conversations with the agents, and the Git commit messages of the repositories you work in
- the first line of every command, file path, search term and URL an agent uses, up to 100 characters each.
  **A password or key inside a command is sent too.** Install with `HINDSIGHT_RETAIN_ACTIONS=0`, or put
  `"retainActions": false` in `~/.hindsight/coding-agent.json`, to leave these lines out for Claude Code, Codex and Pi
- notes an agent writes to its own memory files, and its summary of a repository's structure
- stored memories, when the server combines them or answers a question from them

By default every project is remembered; to choose projects, use `optInOnly` from the
[portable settings](settings/README.md).

Claude Code and Codex survey the structure of a Git repository on their own plan (Claude Code: at most 2 US dollars
of usage each time), and repeat it after about every 20 commits. `"surveyRefreshCommits": 0` in the same file stops
the repeats.

## Options

Set as environment variables before running the installer (`HINDSIGHT_MODEL=gpt-5.4-mini ./install.sh`).

| Variable | Default | Notes |
|----------|---------|-------|
| `HINDSIGHT_MODEL` | auto | Any `slug` in `~/.codex/models_cache.json` |
| `HINDSIGHT_FALLBACK_MODEL` | `claude-haiku-4-5` | Claude model used while the Codex model is rate-limited. `none` = no fallback |
| `HINDSIGHT_REASONING` | `low` | `low`, `medium`, `high`, `xhigh`. `low` is the lowest the Codex models accept. Higher = better memory consolidation, more plan usage |
| `HINDSIGHT_BANK` | `agents` | Shared memory bank name. Unset, a re-install keeps the bank you already use |
| `HINDSIGHT_RETAIN_ACTIONS` | `1` | `0` = keep commands, file paths, search terms and URLs out of what is sent, from the first conversation on. Unset, a re-install keeps your choice |
| `HINDSIGHT_AGENTS` | `claude-code codex hermes pi` | Which agents to connect |
| `HINDSIGHT_PI_PACKAGE` | `git:github.com/cskwork/pi-hindsight-memory` | Pi package source; `npm:pi-hindsight-memory` also works |
| `HINDSIGHT_UI` | `1` | `0` = no web UI |
| `HINDSIGHT_PORT` / `HINDSIGHT_UI_PORT` | `8888` / `9999` | The install stops if another program uses the port |
| `HINDSIGHT_DRY_RUN` | `0` | `1` = only print what would change, the same as `--dry-run` (`-DryRun` on Windows). Anything but `0` or `1` is refused |

With the one-line command, options go in front of `bash`, not in front of `curl`:

```bash
curl -fsSL https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main/bootstrap.sh | HINDSIGHT_PORT=8890 bash
```

The installer is idempotent (safe to re-run) and ends with a real store + recall test through the chosen model.

## Operate

| Task | macOS / Linux | Windows |
|------|---------------|---------|
| Status | `curl http://127.0.0.1:8888/health` | `irm http://127.0.0.1:8888/health` |
| Logs | `~/.hindsight/logs/server.log` | `~\.hindsight\logs\server.log` |
| Restart | `launchctl kickstart -k gui/$(id -u)/io.vectorize.hindsight` | `Stop-ScheduledTask 'Hindsight Server'; Start-ScheduledTask 'Hindsight Server'` |
| Memory stopped saving | Login expired: `CODEX_HOME=~/.hindsight/codex-home codex login` | `$env:CODEX_HOME="$HOME\.hindsight\codex-home"; codex login; Remove-Item Env:CODEX_HOME` |
| Preview the uninstall | `~/.hindsight/setup/uninstall.sh --dry-run` | `uninstall.ps1 -DryRun` |
| Uninstall (keeps data) | `~/.hindsight/setup/uninstall.sh` | `uninstall.ps1` |
| Uninstall and delete every memory, the server login, settings and logs | `~/.hindsight/setup/uninstall.sh --delete-data` | `uninstall.ps1 -DeleteData` |
| List settings backups | `~/.hindsight/setup/restore.sh` | `restore.ps1` |
| Put one backup back | `~/.hindsight/setup/restore.sh <backup>` | `restore.ps1 <backup>` |

On Windows the scripts are in `$HOME\.hindsight\setup`. Run them as
`powershell -ExecutionPolicy Bypass -File "$HOME\.hindsight\setup\uninstall.ps1"`.

`--delete-data` cannot be undone. It also works after a plain uninstall, and `--dry-run` shows first what would go. The
settings backups next to each file stay, and text already sent to OpenAI or Anthropic is outside its reach. It also
removes the shared hook programs in `~/.hindsight/coding-agents`, so disconnect any agent you connected by hand first.
Installs from 2026-12-25 or earlier may not know these options. Older copies ignore both, so even `--dry-run` may
uninstall right away; the data stays. If yours lacks `--delete-data`, run the plain uninstall, then delete
`~/.pg0/instances/hindsight` (memories) and `~/.hindsight/codex-home` (login) yourself. If Windows says a file is in
use, restart the computer first.

## Safety

- The install checks everything first: programs, options, ports and the settings files of the agents you chose. If something is wrong it
  stops before the first change and lists every problem.
- The preview names every file and folder the install creates, changes or replaces, and what is sent to a model provider.
- Existing settings files are copied to `<file>.bak-hindsight-<timestamp>` before each install, uninstall and restore.
- A re-install merges into `~/.hindsight/coding-agent.json` and Hermes' `config.json`: your other settings stay.
- Uninstall removes only Hindsight's entries. It names anything it could not remove and can be run again.
- Restore replaces whole files, so it also undoes later edits of your own. Uninstall alone is usually enough.

## Develop

```bash
node --test              # everything; no dependencies to install
shellcheck -x *.sh lib/common.sh
```

The tests run the real scripts in a temporary home where every outside program is a stand-in, so they never touch
your own settings or services. The Windows script tests need PowerShell: put `pwsh` on PATH or set `PWSH`.

| Path | Holds |
|------|-------|
| `install.*`, `uninstall.*`, `restore.*` | The steps for macOS/Linux (`.sh`) and Windows (`.ps1`) |
| `lib/common.*` | Paths, backups and services shared by those scripts |
| `lib/settings.mjs` | Rules for both systems: model choice, merging settings. No file access |
| `lib/settings-cli.mjs` | Reads and writes the settings files |
| `docs/` | Landing page. `command.js` builds the install commands, `site.js` runs the page |

## License

MIT
