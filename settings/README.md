# Portable Hindsight settings

Use this profile after setting up the local server with the [installer](../README.md). The profile gives the coding agents fast page search on the first prompt. Approved repos use banks named as `coding-agent::<repo-folder-name>`. A repo and its worktrees use the same bank.

### Coding agents

1. Merge the [`coding-agent.json`](coding-agent.json) settings into `~/.hindsight/coding-agent.json`. Keep the existing `apiUrl`, local opt-in paths, and other settings you still need. If there is no config, copy the profile there and match `apiUrl` to your server. Remove the top-level `bankId` when switching to per-project banks. Memory already stored in the old bank stays there.
2. Add each approved Git repo to `optInPaths`. Use paths on the new machine, such as `~/projects/my-repo` on macOS or Linux and `C:/Projects/my-repo` on Windows. The shipped list is empty.
3. Start a fresh agent session in an approved repo. Codex, Claude Code, and the Pi adapter use this shared config. If you also use Antigravity CLI, register its hooks and tools with the same local endpoint before starting a new Agy session.

   ```sh
   npx -y @vectorize-io/hindsight-coding-agents install antigravity-cli
   ```

If two unrelated repos have the same folder name, give them distinct bank IDs with `mapPathToBank` before opting them in. Each entry maps a repo path to a unique bank ID, for example `"~/projects/team-a/api": "team-a-api"`. Add entries only for repos you approve. The installer rewrites the coding-agent config. Save your merged file before reinstalling, then restore it using the endpoint from the new install.

Ask the agent about a past decision in the repo to verify retrieval. If the opening search already found a relevant Hindsight page, the shared guidance tells it to read that page by ID before searching again.

### Hermes

When the installer configures Hermes, it already supplies the settings in [`hermes.json`](hermes.json). For a manual setup, put the file in `hindsight/config.json` under the selected Hermes profile's home (`~/.hermes` for the default profile). Match `api_url` to the running server and preserve the existing `bank_id` when merging. If the plugin is absent, run `hermes -p <profile> plugins install hindsight`. Then run `hermes -p <profile> config set memory.provider hindsight` against that same profile. Hermes uses its own recall policy and the same local server.

The profiles contain settings only. Authenticate on each machine and choose its project paths. Memories live in the server's database.
