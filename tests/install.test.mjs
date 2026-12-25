import assert from "node:assert/strict";
import { lstatSync, symlinkSync } from "node:fs";
import { sandboxTest, stamps } from "./sandbox.mjs";

const CHANGING_CALLS = /^(uv tool install|uv pip|npm install|npx|hermes|pi (install|remove)|launchctl boot|systemctl)/m;

sandboxTest("a dry run explains the plan and changes nothing", (box) => {
  box.write(".claude/settings.json", { model: "x" });
  box.installHermes("honcho");
  const before = box.snapshot();
  const result = box.run("install.sh", ["--dry-run"]);
  assert.equal(result.code, 0, result.all);
  assert.match(result.out, /~\/\.claude\/settings\.json/);
  assert.match(result.out, /memory provider: honcho -> hindsight/);
  assert.match(result.out, /Nothing was changed/);
  assert.deepEqual(box.snapshot(), before);
  assert.doesNotMatch(box.calls(), CHANGING_CALLS);
});

sandboxTest("a dry run through the one-line command leaves no file behind", (box) => {
  for (const [args, env] of [[["--dry-run"], {}], [[], { HINDSIGHT_DRY_RUN: "1" }]]) {
    const result = box.run("bootstrap.sh", args, env);
    assert.equal(result.code, 0, result.all);
    assert.match(result.out, /Nothing was changed/);
    assert.deepEqual(box.snapshot(), []);
    assert.deepEqual(box.temporaryFiles(), []);
  }
});

/** The paths under the headings of a dry run that match, without the trailing slash of a folder. */
const plannedPaths = (out, heading) =>
  out.split("\n==> ").filter((part) => heading.test(part.split("\n")[0]))
    .flatMap((part) => part.split("\n").slice(1)).map((line) => line.trim()).filter((line) => line.startsWith("~/"));

sandboxTest("the preview names every file that the install then writes", (box) => {
  box.write(".codex/config.toml", "");
  box.installHermes("honcho");
  const plan = box.run("bootstrap.sh", ["--dry-run"]).out;
  assert.deepEqual(plannedPaths(plan, /settings files that change/), ["~/.codex/config.toml", "~/.hermes/config.yaml"]);
  const created = plannedPaths(plan, /^New files/);
  for (const path of ["~/.claude/settings.json", "~/.claude.json", "~/.codex/hooks.json", "~/.hindsight/coding-agent.json", "~/.pg0/"]) {
    assert.ok(created.includes(path), path);
  }

  const before = box.snapshot();
  const result = box.run("bootstrap.sh");
  assert.equal(result.code, 0, result.all);
  const planned = [...created, ...plannedPaths(plan, /settings files that change/)];
  const written = box.snapshot().filter((entry) => !before.includes(entry)).map((entry) => `~/${entry.split(" ")[0]}`);
  assert.ok(written.length > 15);
  for (const file of written.filter((name) => !name.includes(".bak-hindsight-"))) {
    assert.ok(planned.some((path) => (path.endsWith("/") ? file.startsWith(path) : file === path)), `not in the preview: ${file}`);
  }

  const again = box.run("bootstrap.sh", ["--dry-run"]).out;
  assert.ok(plannedPaths(again, /settings files that change/).includes("~/.claude/settings.json"));
  assert.ok(plannedPaths(again, /earlier install that are replaced/).includes("~/.hindsight/run-server.sh"));
  assert.doesNotMatch(again, /^ {3}~\/\.hindsight\/codex-home\/$/m, "the login is kept, so it is not listed as new or replaced");
});

sandboxTest("the preview follows the choices", (box) => {
  const { out } = box.run("install.sh", ["--dry-run"], { HINDSIGHT_AGENTS: "codex", HINDSIGHT_UI: "0", HINDSIGHT_FALLBACK_MODEL: "none" });
  assert.match(out, /~\/\.codex\/hooks\.json/);
  assert.doesNotMatch(out, /\.claude|\.pi\/|\.hermes|run-ui|hindsight-ui|control-plane|Anthropic/);
});

sandboxTest("commands and paths can be left out from the first conversation on", (box) => {
  const off = { HINDSIGHT_RETAIN_ACTIONS: "0" };
  assert.match(box.run("install.sh", ["--dry-run"]).out, /Commands, paths sent too, with any password/);
  assert.match(box.run("install.sh", ["--dry-run"], off).out, /Commands, paths left out for Claude Code, Codex and Pi/);
  assert.equal(box.run("install.sh", [], off).code, 0);
  assert.match(box.calls(), /settings before hooks: .*"retainActions":false/);
  assert.equal(box.json(".hindsight/coding-agent.json").retainActions, false);

  assert.equal(box.run("install.sh").code, 0);
  assert.equal(box.json(".hindsight/coding-agent.json").retainActions, false, "a re-install keeps the choice");
  assert.match(box.run("install.sh", ["--dry-run"]).out, /Commands, paths left out/);
});

sandboxTest("the login comes before the programs are installed", (box) => {
  assert.equal(box.run("install.sh").code, 0);
  assert.ok(box.calls().indexOf("codex login status") < box.calls().indexOf("uv tool install"));
});

sandboxTest("a first install works in a home without LaunchAgents", (box) => {
  const result = box.run("install.sh");
  assert.equal(result.code, 0, result.all);
  assert.match(result.out, /Done\. Server: http:\/\/127\.0\.0\.1:8888 {2}bank: agents/);
  assert.ok(box.exists("Library/LaunchAgents/io.vectorize.hindsight.plist"));
  assert.ok(box.exists("Library/LaunchAgents/io.vectorize.hindsight-ui.plist"));
  assert.equal(box.json(".hindsight/coding-agent.json").bankId, "agents");
});

sandboxTest("the one-line command installs from ~/.hindsight/setup", (box) => {
  const result = box.run("bootstrap.sh");
  assert.equal(result.code, 0, result.all);
  assert.ok(box.exists(".hindsight/setup/uninstall.sh"));
  assert.ok(box.exists(".hindsight/setup/lib/settings.mjs"));
});

sandboxTest("a second install keeps the user's privacy settings and backs them up", (box) => {
  const privacy = { optInOnly: true, optInPaths: ["~/work"], dynamicBankId: true };
  assert.equal(box.run("install.sh").code, 0);
  box.write(".hindsight/coding-agent.json", privacy);
  const result = box.run("install.sh");
  assert.equal(result.code, 0, result.all);
  assert.deepEqual(box.json(".hindsight/coding-agent.json"), {
    ...privacy,
    serverMode: "self-hosted",
    apiUrl: "http://127.0.0.1:8888",
  });
  const [stamp] = stamps(box, ".hindsight", "coding-agent.json");
  assert.deepEqual(box.json(`.hindsight/coding-agent.json.bak-hindsight-${stamp}`), privacy);
});

sandboxTest("a settings file linked from a dotfiles folder stays a link", (box) => {
  box.write("dotfiles/coding-agent.json", { optInOnly: true });
  box.write(".hindsight/keep", "");
  symlinkSync(box.path("dotfiles/coding-agent.json"), box.path(".hindsight/coding-agent.json"));
  assert.equal(box.run("install.sh").code, 0);
  assert.ok(lstatSync(box.path(".hindsight/coding-agent.json")).isSymbolicLink());
  assert.equal(box.json("dotfiles/coding-agent.json").optInOnly, true);
  assert.equal(box.json("dotfiles/coding-agent.json").bankId, "agents");
});

sandboxTest(
  "a home folder with a space, a quote and an ampersand works",
  (box) => {
    const result = box.run("install.sh");
    assert.equal(result.code, 0, result.all);
    assert.match(box.read("Library/LaunchAgents/io.vectorize.hindsight.plist"), /it's R&amp;D/);
    assert.match(box.read(".hindsight/server.env"), /CODEX_HOME='.*it'\\''s R&D\/\.hindsight\/codex-home'/);
  },
  { homeName: "it's R&D" },
);

for (const [name, setup, env, message] of [
  ["broken agent settings", (box) => box.write(".claude/settings.json", "{ // note\n}"), {}, /settings\.json is not valid JSON/],
  ["a port in use", () => {}, { BUSY_PORTS: "8888" }, /Port 8888 is already used/],
  ["a web UI port in use", () => {}, { BUSY_PORTS: "9999" }, /Port 9999 is already used/],
  ["a bad port", () => {}, { HINDSIGHT_PORT: "80a" }, /HINDSIGHT_PORT must be a port number/],
  ["the same port twice", () => {}, { HINDSIGHT_PORT: "9999" }, /must differ/],
  ["an unknown agent", () => {}, { HINDSIGHT_AGENTS: "codex cursor" }, /does not know 'cursor'/],
  ["a bad choice about commands", () => {}, { HINDSIGHT_RETAIN_ACTIONS: "no" }, /HINDSIGHT_RETAIN_ACTIONS must be 0 or 1/],
  ["a bad reasoning level", () => {}, { HINDSIGHT_REASONING: "max" }, /HINDSIGHT_REASONING must be/],
]) {
  sandboxTest(`the install stops before any change on ${name}`, (box) => {
    setup(box);
    const before = box.snapshot();
    const result = box.run("install.sh", [], env);
    assert.equal(result.code, 1);
    assert.match(result.err, message);
    assert.deepEqual(box.snapshot(), before);
    assert.doesNotMatch(box.calls(), CHANGING_CALLS);
  });
}

sandboxTest(
  "every missing program is reported at once",
  (box) => {
    const result = box.run("install.sh", ["--dry-run"]);
    assert.equal(result.code, 1);
    assert.match(result.err, /uv is missing/);
    assert.match(result.err, /codex CLI is missing/);
  },
  { without: ["uv", "codex"] },
);

sandboxTest(
  "a missing Node.js is reported, not a crash",
  (box) => {
    const result = box.run("install.sh", ["--dry-run"]);
    assert.equal(result.code, 1);
    assert.match(result.err, /Node\.js 18 or newer is missing/);
    assert.doesNotMatch(result.err, /command not found/);
  },
  { without: ["node", "npx"] },
);

sandboxTest("our own running server does not count as a port in use", (box) => {
  assert.equal(box.run("install.sh").code, 0);
  const result = box.run("install.sh", [], { BUSY_PORTS: "8888 9999" });
  assert.equal(result.code, 0, result.all);
});

sandboxTest("a failed step says how to undo it", (box) => {
  box.write(".claude/settings.json", {});
  const result = box.run("install.sh", [], { NPM_FAILS: "1" });
  assert.equal(result.code, 1);
  assert.match(result.err, /npm error EACCES/);
  assert.match(result.err, /uninstall\.sh/);
  assert.match(result.err, new RegExp(`restore\\.sh ${stamps(box, ".claude", "settings.json")[0]}`));
});

sandboxTest("options choose the agents, the bank, the web UI and the fallback", (box) => {
  const result = box.run("install.sh", [], {
    HINDSIGHT_AGENTS: "codex",
    HINDSIGHT_UI: "0",
    HINDSIGHT_FALLBACK_MODEL: "none",
    HINDSIGHT_BANK: "team",
  });
  assert.equal(result.code, 0, result.all);
  assert.match(box.calls(), /hindsight-coding-agents install codex --server/);
  assert.doesNotMatch(box.calls(), /^pi install/m);
  assert.equal(box.exists("Library/LaunchAgents/io.vectorize.hindsight-ui.plist"), false);
  assert.doesNotMatch(box.read(".hindsight/server.env"), /LLM_1_/);
  assert.equal(box.json(".hindsight/coding-agent.json").bankId, "team");
});

sandboxTest("turning the web UI off removes the one installed before", (box) => {
  assert.equal(box.run("install.sh").code, 0);
  assert.equal(box.run("install.sh", [], { HINDSIGHT_UI: "0" }).code, 0);
  assert.equal(box.exists("Library/LaunchAgents/io.vectorize.hindsight-ui.plist"), false);
  assert.ok(box.exists("Library/LaunchAgents/io.vectorize.hindsight.plist"));
});

sandboxTest("Linux gets systemd services and uninstall removes them", (box) => {
  const linux = { FAKE_OS: "Linux" };
  const result = box.run("install.sh", [], linux);
  assert.equal(result.code, 0, result.all);
  assert.match(box.read(".config/systemd/user/hindsight.service"), /ExecStart=".*run-server\.sh"/);
  assert.ok(box.exists(".config/systemd/user/hindsight-ui.service"));
  assert.equal(box.run("uninstall.sh", [], linux).code, 0);
  assert.equal(box.exists(".config/systemd/user/hindsight.service"), false);
  assert.equal(box.exists(".config/systemd/user/hindsight-ui.service"), false);
});

sandboxTest("a mistyped HINDSIGHT_DRY_RUN is refused instead of running for real", (box) => {
  for (const script of ["bootstrap.sh", "install.sh", "uninstall.sh", "restore.sh"]) {
    for (const value of ["true", "yes", "2"]) {
      const result = box.run(script, [], { HINDSIGHT_DRY_RUN: value });
      assert.equal(result.code, 1, script);
      assert.match(result.err, /HINDSIGHT_DRY_RUN must be 0 or 1/);
    }
  }
  assert.deepEqual(box.snapshot(), []);
  assert.doesNotMatch(box.calls(), CHANGING_CALLS);
});

sandboxTest("a broken settings file only matters for the agents you chose", (box) => {
  box.write(".hermes/hindsight/config.json", "{,");
  box.write(".pi/agent/settings.json", "{,");
  assert.equal(box.run("install.sh", ["--dry-run"], { HINDSIGHT_AGENTS: "codex" }).code, 0);
  for (const agent of ["hermes", "pi"]) {
    const result = box.run("install.sh", ["--dry-run"], { HINDSIGHT_AGENTS: agent });
    assert.equal(result.code, 1, agent);
    assert.match(result.err, /is not valid JSON/);
  }
});

sandboxTest("an unknown option changes nothing", (box) => {
  for (const script of ["install.sh", "uninstall.sh", "restore.sh"]) {
    assert.equal(box.run(script, ["--dryrun"]).code, 1);
  }
  assert.deepEqual(box.snapshot(), []);
  assert.doesNotMatch(box.calls(), CHANGING_CALLS);
});
