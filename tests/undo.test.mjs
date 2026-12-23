import assert from "node:assert/strict";
import { sandboxTest, stamps } from "./sandbox.mjs";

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
