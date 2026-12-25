// The Windows scripts, run by PowerShell with stand-ins for Scheduled Tasks, ports and web requests.
// Needs `pwsh` on PATH or in PWSH. Without it only the text checks run, and the rest says it was skipped.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { chmodSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { REPO, sandboxTest, stamps } from "./sandbox.mjs";

const PWSH = process.env.PWSH ?? "pwsh";
const missing = spawnSync(PWSH, ["-NoProfile", "-Command", "exit 0"]).status !== 0;
const options = { skip: missing && "PowerShell (pwsh) is not installed" };

const STAND_INS = `
$state = Join-Path $env:ROOT 'tasks'; New-Item -ItemType Directory -Force $state | Out-Null
function Log($text) { Add-Content (Join-Path $env:ROOT 'calls.log') $text }
function Get-ScheduledTask($TaskName, $ErrorAction) { if (Test-Path (Join-Path $state $TaskName)) { $TaskName } }
function Register-ScheduledTask($TaskName, $Action, $Trigger, $Settings, [switch]$Force) { Set-Content (Join-Path $state $TaskName) $Action }
function Unregister-ScheduledTask($TaskName, [switch]$Confirm, $ErrorAction) { Remove-Item (Join-Path $state $TaskName) }
function Start-ScheduledTask($TaskName) { Log "start $TaskName" }
function Stop-ScheduledTask($TaskName, $ErrorAction) {}
function New-ScheduledTaskAction($Execute, $Argument) { "$Execute $Argument" }
function New-ScheduledTaskTrigger([switch]$AtLogOn, $User) { 'logon' }
function New-ScheduledTaskSettingsSet { 'settings' }
function Get-NetTCPConnection($LocalPort, $State, $ErrorAction) {
  if ("$env:OTHER_PORTS" -split ' ' -contains "$LocalPort") { [pscustomobject]@{ OwningProcess = 111 } }
  if ("$env:OUR_PORTS" -split ' ' -contains "$LocalPort") { [pscustomobject]@{ OwningProcess = 222 } }
}
function Get-CimInstance($Class, $Filter, $ErrorAction) {
  [pscustomobject]@{ CommandLine = $(if ($Filter -match '222') { 'C:\\tools\\hindsight-api.exe' } else { 'nginx.exe' }) }
}
function Stop-Process($Id, [switch]$Force, $ErrorAction) { Log "stop process $Id" }
function Invoke-RestMethod($Uri, $Method, $ContentType, $Body, $TimeoutSec) { @{ text = 'Dana prefers PostgreSQL' } }
`;

function run(box, script, args = "", env = {}) {
  writeFileSync(join(box.root, "stand-ins.ps1"), STAND_INS);
  const command = `. '${join(box.root, "stand-ins.ps1")}'; try { & '${join(REPO, script)}' ${args} } catch { "$_"; exit 1 }; exit $LASTEXITCODE`;
  const result = spawnSync(PWSH, ["-NoProfile", "-NonInteractive", "-Command", command], {
    env: { ...box.env, POWERSHELL_TELEMETRY_OPTOUT: "1", ...env },
    encoding: "utf8",
  });
  return { code: result.status, all: result.stdout + result.stderr };
}

/** Program files the Windows scripts look for by their Windows names. */
function addWindowsPrograms(box) {
  for (const file of [join(box.env.BIN, "hindsight-api.exe"), join(box.env.BIN, "..", "hindsight-control-plane.cmd")]) {
    writeFileSync(file, "");
  }
}

function windowsTest(name, body) {
  sandboxTest(`Windows: ${name}`, (box) => {
    addWindowsPrograms(box);
    body(box);
  }, {}, options);
}

test("Windows scripts are ASCII, so PowerShell 5.1 reads them the same in every code page", () => {
  const scripts = readdirSync(REPO, { recursive: true }).filter((name) => name.endsWith(".ps1"));
  assert.equal(scripts.length, 5);
  for (const name of scripts) assert.match(readFileSync(join(REPO, name), "latin1"), /^[\x00-\x7F]*$/, name);
});

windowsTest("a dry run explains the plan and changes nothing", (box) => {
  box.write(".claude/settings.json", { model: "x" });
  const before = box.snapshot();
  const result = run(box, "install.ps1", "-DryRun");
  assert.equal(result.code, 0, result.all);
  assert.match(result.all, /~[\\/]\.claude[\\/]settings\.json/);
  assert.match(result.all, /Nothing was changed/);
  assert.deepEqual(box.snapshot().filter((line) => !/^\.(cache|local|config)\/powershell/.test(line)), before);
});

windowsTest("the preview separates new files from changed ones and says what is sent", (box) => {
  box.write(".claude/settings.json", {});
  const shown = run(box, "install.ps1", "-DryRun", { HINDSIGHT_AGENTS: "claude-code codex", HINDSIGHT_RETAIN_ACTIONS: "0" });
  assert.equal(shown.code, 0, shown.all);
  assert.match(shown.all, /settings files that change[^\n]*\n {3}~[\\/]\.claude[\\/]settings\.json\n\n==> New files and folders\n[\s\S]*\.codex[\\/]hooks\.json[\s\S]*\.pg0/);
  assert.match(shown.all, /Commands, paths left out/);
  assert.match(run(box, "install.ps1", "-DryRun").all, /Commands, paths sent too/);
});

windowsTest("-DeleteData deletes the memories and the login, and nothing else", (box) => {
  assert.equal(run(box, "install.ps1", "", { HINDSIGHT_RETAIN_ACTIONS: "0" }).code, 0);
  assert.equal(box.json(".hindsight/coding-agent.json").retainActions, false);
  box.write(".pg0/instances/hindsight/data/base", "memories");
  box.write(".pg0/installation/postgres", "");
  box.write(".hindsight/codex-home/auth.json", "{}");
  box.write(".hindsight/notes/mine.txt", "mine");
  const preview = run(box, "uninstall.ps1", "-DeleteData -DryRun");
  assert.match(preview.all, /deleted for good/);
  assert.ok(box.exists(".pg0/instances/hindsight/data/base"));
  const result = run(box, "uninstall.ps1", "-DeleteData");
  assert.equal(result.code, 0, result.all);
  assert.match(result.all, /notes/);
  const left = box.snapshot().map((entry) => entry.split(" ")[0]).filter((name) => /^\.(pg0|hindsight)/.test(name));
  assert.deepEqual(left, [".hindsight/notes/mine.txt"]);
});

windowsTest("an unknown option is refused instead of installing", (box) => {
  for (const script of ["install.ps1", "uninstall.ps1", "restore.ps1"]) {
    assert.notEqual(run(box, script, "--dry-run").code, 0, script);
  }
  assert.equal(box.exists(".hindsight"), false);
});

windowsTest("a mistyped HINDSIGHT_DRY_RUN is refused instead of running for real", (box) => {
  for (const script of ["bootstrap.ps1", "install.ps1", "uninstall.ps1", "restore.ps1"]) {
    const result = run(box, script, "", { HINDSIGHT_DRY_RUN: "true" });
    assert.equal(result.code, 1, script);
    assert.match(result.all, /HINDSIGHT_DRY_RUN must be 0 or 1/);
  }
  assert.equal(box.exists(".hindsight"), false);
});

windowsTest("a broken settings file only matters for the agents you chose", (box) => {
  box.write(".hermes/hindsight/config.json", "{,");
  assert.equal(run(box, "install.ps1", "-DryRun", { HINDSIGHT_AGENTS: "codex" }).code, 0);
  assert.equal(run(box, "install.ps1", "-DryRun", { HINDSIGHT_AGENTS: "hermes" }).code, 1);
});

windowsTest("install, second install and uninstall keep the user's settings", (box) => {
  const privacy = { optInOnly: true, optInPaths: ["~/work"], dynamicBankId: true };
  box.write(".hindsight/coding-agent.json", privacy);
  box.write(".hermes/hermes-agent/venv/Scripts/python.exe", "");
  box.write(".hermes/config.yaml", "memory:\n  provider: honcho\n");
  chmodSync(box.path(".hermes/hermes-agent/venv/Scripts/python.exe"), 0o755);

  for (let round = 0; round < 2; round++) {
    const result = run(box, "install.ps1", "", { HINDSIGHT_PORT: "4530", HINDSIGHT_UI_PORT: "4531" });
    assert.equal(result.code, 0, result.all);
    assert.match(result.all, /Done\. Server: http:\/\/127\.0\.0\.1:4530 {2}bank: one per project/);
  }
  assert.equal(box.json(".hindsight/coding-agent.json").optInOnly, true);
  assert.equal(stamps(box, ".hindsight", "coding-agent.json").length, 2);
  assert.match(box.read(".hermes/config.yaml"), /provider: hindsight/);
  assert.match(box.read(".hindsight/run-server.ps1"), /HINDSIGHT_API_PORT = '4530'/);

  const removed = run(box, "uninstall.ps1", "", { OTHER_PORTS: "8888 9999 4531", OUR_PORTS: "4530" });
  assert.equal(removed.code, 0, removed.all);
  assert.match(box.calls(), /stop process 222/);
  assert.doesNotMatch(box.calls(), /stop process 111/, "another program on the port keeps running");
  assert.match(box.read(".hermes/config.yaml"), /provider: honcho/);
  assert.match(box.calls(), /^pi remove git:github/m);
});

windowsTest("the install stops before any change on a port in use or broken settings", (box) => {
  box.write(".codex/hooks.json", "{,}");
  const result = run(box, "install.ps1", "", { OTHER_PORTS: "8888" });
  assert.equal(result.code, 1);
  assert.match(result.all, /Port 8888 is already used/);
  assert.match(result.all, /hooks\.json is not valid JSON/);
  assert.equal(box.exists(".hindsight"), false);
});

windowsTest("an uninstall that could not disconnect says so", (box) => {
  const result = run(box, "uninstall.ps1", "", { NPX_FAILS: "1" });
  assert.equal(result.code, 1);
  assert.match(result.all, /Not removed: Claude Code and Codex/);
});

windowsTest("restore puts a backup back and refuses other names", (box) => {
  box.write(".codex/config.toml", "new");
  box.write(".codex/config.toml.bak-hindsight-20260101120000", "old");
  assert.match(run(box, "restore.ps1").all, /20260101120000 .*earlier version/);
  assert.equal(run(box, "restore.ps1", "latest").code, 1);
  assert.equal(run(box, "restore.ps1", "20260101120000 -DryRun").code, 0);
  assert.equal(box.read(".codex/config.toml"), "new");
  assert.equal(run(box, "restore.ps1", "20260101120000").code, 0);
  assert.equal(box.read(".codex/config.toml"), "old");
});
