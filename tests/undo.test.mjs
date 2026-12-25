import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { relative } from "node:path";
import { REPO, sandboxTest, stamps } from "./sandbox.mjs";

sandboxTest("uninstall gives Hermes its previous memory provider back, also after a re-install", (box) => {
  box.installHermes("honcho");
  assert.equal(box.run("install.sh").code, 0);
  assert.equal(box.run("install.sh").code, 0);
  assert.match(box.read(".hermes/config.yaml"), /provider: hindsight/);
  const plan = box.run("uninstall.sh", ["--dry-run"]);
  assert.match(plan.out, /memory provider: hindsight -> honcho/);
  assert.match(box.read(".hermes/config.yaml"), /provider: hindsight/);
  assert.equal(box.run("uninstall.sh").code, 0);
  assert.match(box.read(".hermes/config.yaml"), /provider: honcho/);
});

sandboxTest("uninstall leaves a Hermes provider alone when it is not ours", (box) => {
  box.installHermes("mem0  # chosen later");
  assert.equal(box.run("uninstall.sh").code, 0);
  assert.doesNotMatch(box.calls(), /^hermes/m);
});

sandboxTest("uninstall removes the Pi package and nothing else from Pi", (box) => {
  assert.equal(box.run("install.sh").code, 0);
  assert.equal(box.run("uninstall.sh").code, 0);
  assert.match(box.calls(), /^pi remove git:github\.com\/cskwork\/pi-hindsight-memory$/m);
  assert.doesNotMatch(box.calls(), /pi remove npm:pi-simplify/);
});

sandboxTest("an uninstall that could not disconnect says so and can be repeated", (box) => {
  assert.equal(box.run("install.sh").code, 0);
  const failed = box.run("uninstall.sh", [], { NPX_FAILS: "1" });
  assert.equal(failed.code, 1);
  assert.match(failed.err, /Not removed:\n {3}- Claude Code and Codex/);
  assert.doesNotMatch(failed.out, /Stopped and disconnected/);
  const repeated = box.run("uninstall.sh");
  assert.equal(repeated.code, 0, repeated.all);
  assert.match(repeated.out, /Stopped and disconnected/);
});

sandboxTest("a service that will not stop keeps its entry and is reported", (box) => {
  assert.equal(box.run("install.sh").code, 0);
  const result = box.run("uninstall.sh", [], { STUCK: "1" });
  assert.equal(result.code, 1);
  assert.match(result.err, /- Memory server/);
  assert.ok(box.exists("Library/LaunchAgents/io.vectorize.hindsight.plist"));
});

sandboxTest("restore lists the backups and puts one back", (box) => {
  assert.match(box.run("restore.sh").out, /No backups yet/);
  box.write(".claude/settings.json", { model: "before" });
  assert.equal(box.run("install.sh").code, 0);
  assert.equal(box.json(".claude/settings.json").model, undefined);
  const [stamp] = stamps(box, ".claude", "settings.json");
  assert.match(box.run("restore.sh").out, new RegExp(`${stamp} +1 files +before install`));

  const preview = box.run("restore.sh", [stamp, "--dry-run"]);
  assert.match(preview.out, /replace {3}~\/\.claude\/settings\.json/);
  assert.equal(box.json(".claude/settings.json").model, undefined);

  assert.equal(box.run("restore.sh", [stamp]).code, 0);
  assert.equal(box.json(".claude/settings.json").model, "before");
  assert.equal(stamps(box, ".claude", "settings.json").length, 2, "the replaced file is backed up too");
  assert.match(box.run("restore.sh", [stamp]).out, /already matches/);
});

sandboxTest("restore reads backups made by the first version and refuses other names", (box) => {
  box.write(".codex/config.toml", "new");
  box.write(".codex/config.toml.bak-hindsight-20260101120000", "old");
  assert.match(box.run("restore.sh").out, /20260101120000 .*earlier version/);
  for (const name of ["../../etc", "latest", "20990101000000"]) {
    assert.equal(box.run("restore.sh", [name]).code, 1);
  }
  assert.equal(box.run("restore.sh", ["20260101120000"]).code, 0);
  assert.equal(box.read(".codex/config.toml"), "old");
});

sandboxTest("a dry run of the uninstall does not even create Pi's folder", (box) => {
  const result = box.run("uninstall.sh", ["--dry-run"]);
  assert.equal(result.code, 0, result.all);
  assert.equal(box.exists(".pi"), false);
});

/** An install with a database, a login and files of other tools next to them. */
function installWithData(box) {
  assert.equal(box.run("bootstrap.sh").code, 0);
  box.write(".pg0/instances/hindsight/data/base", "memories");
  box.write(".pg0/installation/18/postgres", "");
  box.write(".hindsight/codex-home/auth.json", "{}");
  box.write(".hindsight/logs/server.log", "log");
  return relative(REPO, box.path(".hindsight/setup/uninstall.sh"));
}

sandboxTest("a plain uninstall keeps the data and says how to delete it", (box) => {
  const script = installWithData(box);
  const result = box.run(script);
  assert.equal(result.code, 0, result.all);
  assert.match(result.out, /~\/\.hindsight\/setup\/uninstall\.sh --delete-data/);
  assert.ok(box.exists(".pg0/instances/hindsight/data/base"));
  assert.ok(box.exists(".hindsight/codex-home/auth.json"));

  const later = box.run(script, ["--delete-data"]);
  assert.equal(later.code, 0, later.all);
  assert.equal(box.exists(".pg0"), false, "deleting still works after a plain uninstall");
});

sandboxTest("--delete-data shows first, then deletes the memories, the login and the settings", (box) => {
  box.write(".claude/settings.json", { model: "x" });
  const script = installWithData(box);
  const before = box.snapshot();
  const preview = box.run(script, ["--delete-data", "--dry-run"]);
  assert.match(preview.out, /deleted for good\n {3}Your memories +~\/\.pg0\/instances\/hindsight\n {3}ChatGPT login +~\/\.hindsight\/codex-home/);
  assert.deepEqual(box.snapshot(), before);

  const result = box.run(script, ["--delete-data"]);
  assert.equal(result.code, 0, result.all);
  assert.match(result.out, /memories are gone from this computer/);
  assert.equal(box.exists(".pg0"), false);
  assert.equal(box.exists(".hindsight"), false);
  assert.ok(stamps(box, ".claude", "settings.json").length > 0, "the settings backups stay");
});

sandboxTest("--delete-data keeps what other programs put in the same folders", (box) => {
  const script = installWithData(box);
  box.write(".pg0/instances/other/data/base", "theirs");
  box.write(".hindsight/notes/mine.txt", "mine");
  const result = box.run(script, ["--delete-data"]);
  assert.equal(result.code, 0, result.all);
  assert.match(result.out, /did not make it:\n {5}~\/\.hindsight\/notes/);
  const left = box.snapshot().map((entry) => entry.split(" ")[0]).filter((name) => /^\.(pg0|hindsight)/.test(name));
  assert.deepEqual(left, [".hindsight/notes/mine.txt", ".pg0/installation/18/postgres", ".pg0/instances/other/data/base"]);
});

sandboxTest("nothing is deleted while an agent is still connected", (box) => {
  const script = installWithData(box);
  const result = box.run(script, ["--delete-data"], { NPX_FAILS: "1" });
  assert.equal(result.code, 1);
  assert.match(result.err, /- Memories and login, kept until the rest is removed/);
  assert.ok(box.exists(".pg0/instances/hindsight/data/base"));
  assert.ok(box.exists(".hindsight/codex-home/auth.json"));
});

sandboxTest("a database that a killed server left running is stopped before it is deleted", (box) => {
  const script = installWithData(box);
  const database = spawn("/bin/sleep", ["60"], { argv0: "postgres", stdio: "ignore" });
  const isRunning = () => /postgres/.test(spawnSync("ps", ["-p", String(database.pid), "-o", "comm="], { encoding: "utf8" }).stdout);
  assert.ok(isRunning());
  box.write(".pg0/instances/hindsight/data/postmaster.pid", `${database.pid}\n`);
  const result = box.run(script, ["--delete-data"]);
  assert.equal(result.code, 0, result.all);
  assert.equal(box.exists(".pg0"), false);
  assert.equal(isRunning(), false);
});
