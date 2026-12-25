// A temporary home and a PATH where every outside program is a stand-in that logs its calls.
// The scripts under test can therefore never reach the real home, services or network.
import { spawnSync } from "node:child_process";
import {
  chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, relative } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";

export const REPO = dirname(dirname(fileURLToPath(import.meta.url)));

const STAND_INS = {
  uname: `echo "\${FAKE_OS:-Darwin}"`,
  uv: `[ "$1 $2" = "tool dir" ] && echo "$BIN"; exit 0`,
  npm: `[ "$1" = prefix ] && dirname "$BIN"
if [ "$1" = install ] && [ "\${NPM_FAILS:-0}" = 1 ]; then echo "npm error EACCES" >&2; exit 1; fi
exit 0`,
  // Writes the same files as @vectorize-io/hindsight-coding-agents 0.10.1, and shows whether the
  // privacy settings were there before the hooks.
  npx: `[ "\${NPX_FAILS:-0}" = 1 ] && exit 1
skills() { for name in hindsight-coding-agent hindsight-coding-agent-setup; do mkdir -p "$1/$name"; touch "$1/$name/SKILL.md"; done; }
if [ "$3" = install ]; then
  echo "settings before hooks: $(tr -d ' \\n' < "$HOME/.hindsight/coding-agent.json")" >> "$ROOT/calls.log"
  mkdir -p "$HOME/.hindsight/coding-agents/dist"
  touch "$HOME/.hindsight/coding-agents/dist/pi.js"
  if [[ "$*" = *claude-code* ]]; then
    skills "$HOME/.claude/skills"
    echo '{"hooks":{"hindsight":true}}' > "$HOME/.claude/settings.json"
    echo '{"mcpServers":{"hindsight":{}}}' > "$HOME/.claude.json"
  fi
  if [[ "$*" = *" codex "* ]]; then
    skills "$HOME/.agents/skills"
    mkdir -p "$HOME/.codex"
    echo '{"hooks":{"hindsight":true}}' > "$HOME/.codex/hooks.json"
    echo '[features]' > "$HOME/.codex/config.toml"
  fi
fi
exit 0`,
  codex: `exit 0`,
  claude: `exit 0`,
  hermes: `if [ "$1 $2 $3" = "config set memory.provider" ]; then printf 'memory:\\n  provider: %s\\n' "$4" > "$HOME/.hermes/config.yaml"; fi
if [ "$1 $2" = "memory off" ]; then printf 'memory:\\n  provider: ""\\n' > "$HOME/.hermes/config.yaml"; fi`,
  // Like the real Pi, every command creates the settings folder.
  pi: `state="$ROOT/pi-packages"
mkdir -p "$HOME/.pi/agent"
if [ "$1" = install ]; then
  echo "  $2" > "$state"
  echo '{"packages":[]}' > "$HOME/.pi/agent/settings.json"
  mkdir -p "$HOME/.pi/agent/git/\${2#git:}" && touch "$HOME/.pi/agent/git/\${2#git:}/package.json"
fi
if [ "$1" = remove ]; then : > "$state"; fi
if [ "$1" = list ]; then echo "User packages:"; echo "  npm:pi-simplify"; cat "$state" 2>/dev/null; fi
exit 0`,
  launchctl: `if [ "$1" = bootstrap ]; then touch "$ROOT/$(basename "$3" .plist).running"; fi
if [ "$1" = bootout ] && [ "\${STUCK:-0}" = 0 ]; then /bin/rm -f "$ROOT/$(basename "$2").running"; fi
if [ "$1" = print ]; then [ -e "$ROOT/$(basename "$2").running" ]; fi`,
  systemctl: `exit 0`,
  sleep: `exit 0`,
  // Exit code 7 is curl's "connection refused", which means the port is free.
  curl: `url="\${@: -1}"
if [[ "$*" = *"-o /dev/null --max-time"* ]]; then
  port="\${url##*:}"
  [[ " \${BUSY_PORTS:-} " = *" \${port%/} "* ]] && exit 0
  exit 7
fi
if [[ "$*" = */recall* ]]; then echo '{"results":[{"text":"Dana prefers PostgreSQL"}]}'; fi
if [[ "$*" = *archive/refs* ]]; then tar cz -C "$(dirname "$REPO")" --exclude .git "$(basename "$REPO")"; fi
exit 0`,
};

/** One folder of stand-ins per set of programs: macOS scans every new executable, so reuse them. */
const programFolders = new Map();
function programFolder(without) {
  const key = without.join(" ");
  if (!programFolders.has(key)) programFolders.set(key, createPrograms(without));
  return programFolders.get(key);
}
process.on("exit", () => {
  for (const bin of programFolders.values()) rmSync(dirname(bin), { recursive: true, force: true });
});

function createPrograms(without) {
  const bin = join(mkdtempSync(join(tmpdir(), "hindsight-programs-")), "bin");
  mkdirSync(bin);
  const add = (name, body) => {
    writeFileSync(join(bin, name), `#!/bin/bash\n${body}\n`);
    chmodSync(join(bin, name), 0o755);
  };
  for (const [name, body] of Object.entries(STAND_INS)) {
    if (!without.includes(name)) add(name, `echo "${name} $*" >> "$ROOT/calls.log"\n${body}`);
  }
  add("hindsight-api", "exit 0");
  add("hindsight-control-plane", "exit 0");
  if (!without.includes("node")) symlinkSync(process.execPath, join(bin, "node"));
  return bin;
}

function createSandbox({ without = [], homeName = "home" } = {}) {
  const root = mkdtempSync(join(tmpdir(), "hindsight-setup-"));
  const home = join(root, homeName);
  const bin = programFolder(without);
  const log = join(root, "calls.log");
  mkdirSync(home);
  mkdirSync(join(root, "tmp"));
  writeFileSync(log, "");

  const env = {
    HOME: home, ROOT: root, BIN: bin, REPO,
    PATH: `${bin}:/usr/bin:/bin:/usr/sbin:/sbin`,
    TMPDIR: join(root, "tmp"),
    LANG: "en_US.UTF-8",
  };
  const path = (name) => join(home, name);
  const write = (name, content) => {
    mkdirSync(dirname(path(name)), { recursive: true });
    writeFileSync(path(name), typeof content === "string" ? content : JSON.stringify(content));
  };

  return {
    home,
    root,
    env,
    path,
    write,
    read: (name) => readFileSync(path(name), "utf8"),
    json: (name) => JSON.parse(readFileSync(path(name), "utf8")),
    exists: (name) => existsSync(path(name)),
    calls: () => readFileSync(log, "utf8"),
    installHermes(provider) {
      write(".hermes/hermes-agent/venv/bin/python", "#!/bin/bash\n");
      chmodSync(path(".hermes/hermes-agent/venv/bin/python"), 0o755);
      write(".hermes/config.yaml", `model: x\nmemory:\n  provider: ${provider}\n`);
    },
    /** Uses /bin/bash, which is the old 3.2 on macOS and what a new Mac runs. */
    run(script, args = [], extraEnv = {}) {
      const result = spawnSync("/bin/bash", [join(REPO, script), ...args], {
        env: { ...env, ...extraEnv },
        encoding: "utf8",
      });
      return { code: result.status, out: result.stdout, err: result.stderr, all: result.stdout + result.stderr };
    },
    /** Path, permissions and content of every file in the home. */
    snapshot() {
      return readdirSync(home, { recursive: true, withFileTypes: true })
        .filter((entry) => entry.isFile())
        .map((entry) => join(entry.parentPath ?? entry.path, entry.name))
        .sort()
        .map((file) => `${relative(home, file)} ${statSync(file).mode.toString(8)} ${readFileSync(file, "utf8")}`);
    },
    temporaryFiles: () => readdirSync(join(root, "tmp")),
    remove: () => rmSync(root, { recursive: true, force: true }),
  };
}

/** A test with its own sandbox, removed afterwards. */
export function sandboxTest(name, body, sandboxOptions, testOptions) {
  test(name, testOptions, () => {
    const box = createSandbox(sandboxOptions);
    try {
      body(box);
    } finally {
      box.remove();
    }
  });
}

/** Stamps of the backups of one settings file, oldest first. */
export const stamps = (box, folder, file) =>
  readdirSync(box.path(folder))
    .filter((name) => name.startsWith(`${file}.bak-hindsight-`))
    .map((name) => name.split("-").at(-1))
    .sort();
