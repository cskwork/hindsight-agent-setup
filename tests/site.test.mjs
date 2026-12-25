import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { AGENTS, DEFAULTS, buildCommands, findProblem } from "../docs/command.js";
import { mergeCodingAgent } from "../lib/settings.mjs";
import { REPO, sandboxTest } from "./sandbox.mjs";

const page = readFileSync(join(REPO, "docs/index.html"), "utf8");
const plainText = (html) =>
  html.replace(/<[^>]+>/g, "").replaceAll("&lt;", "<").replaceAll("&gt;", ">").replaceAll("&amp;", "&");
const codeBlock = (id) => plainText(page.match(new RegExp(`<code id="${id}">([\\s\\S]*?)</code>`))[1]);

test("without choices the commands are the plain one-liners", () => {
  assert.match(buildCommands("mac").install, /^curl -fsSL \S+\/bootstrap\.sh \| bash$/);
  assert.match(buildCommands("win").install, /^irm \S+\/bootstrap\.ps1 \| iex$/);
});

test("the page shows the default commands before any script runs", () => {
  for (const system of ["mac", "win"]) {
    const { preview, install } = buildCommands(system, DEFAULTS);
    assert.equal(codeBlock(`${system}Preview`), preview);
    assert.equal(codeBlock(`${system}Install`), install);
  }
});

test("the shell command hands every choice to the installer", () => {
  const { install, preview } = buildCommands("mac", { agents: ["codex", "pi"], webUi: false, claudeFallback: false, keepActionsOut: true, bank: "team" });
  const print = 'echo "$HINDSIGHT_AGENTS|$HINDSIGHT_UI|$HINDSIGHT_FALLBACK_MODEL|$HINDSIGHT_RETAIN_ACTIONS|$HINDSIGHT_BANK|$*"';
  const run = (command) =>
    spawnSync("/bin/bash", ["-c", command.replace(/^curl \S+ \S+/, `printf '%s' '${print}'`)], { encoding: "utf8" }).stdout.trim();
  assert.equal(run(install), "codex pi|0|none|0|team|");
  assert.equal(run(preview), "codex pi|0|none|0|team|--dry-run");
});

test("the PowerShell command removes the variables it sets", () => {
  const { install, preview } = buildCommands("win", { ...DEFAULTS, agents: ["codex"] });
  assert.match(install, /^\$env:HINDSIGHT_AGENTS='codex'; irm .* \| iex; Remove-Item Env:HINDSIGHT_AGENTS$/);
  assert.match(preview, /Remove-Item Env:HINDSIGHT_AGENTS, Env:HINDSIGHT_DRY_RUN$/);
});

test("choices that cannot be installed or would break the command are refused", () => {
  assert.equal(findProblem(DEFAULTS), null);
  assert.equal(findProblem({ ...DEFAULTS, agents: [] }), "agents");
  for (const bank of ['a"; echo x; "', "$(id)", "a b", "'", "-x", "기억", "a".repeat(65)]) {
    assert.equal(findProblem({ ...DEFAULTS, bank }), "bank", bank);
  }
  for (const bank of ["agents", "team-1", "a.b_c"]) assert.equal(findProblem({ ...DEFAULTS, bank }), null);
});

test("the options form offers every agent the installer knows", () => {
  for (const agent of AGENTS) assert.match(page, new RegExp(`name="${agent}"`));
});

const withoutTags = (html) => plainText(html).replace(/\s+/g, " ");
const inLanguage = (html, lang) =>
  [...html.matchAll(new RegExp(`<(span|p|dd) lang="${lang}">([\\s\\S]*?)</\\1>`, "g"))].map((match) => withoutTags(match[2])).join(" ");

// Upstream saves "<tool> <first line of its command, path, pattern or URL, 100 characters>" (retainActions, on by default).
test("the page and README say that commands, paths and search terms are sent, and how to stop it", () => {
  const sent = page.match(/<div class="out">([\s\S]*?)<\/ul>/)[1];
  assert.match(inLanguage(sent, "ko"), /명령어, 파일 경로, 검색어, 웹 주소.*비밀번호/);
  assert.match(inLanguage(sent, "en"), /command, file path, search term and web address.*password/);
  assert.equal(codeBlock("noActions"), '"retainActions": false,');
  assert.match(readFileSync(join(REPO, "README.md"), "utf8"), /password or key inside a command is sent[\s\S]*"retainActions": false/);
  assert.match(readFileSync(join(REPO, "AGENTS.md"), "utf8"), /password inside a command is sent[\s\S]*"retainActions": false/);
});

// Upstream repeats the survey after 20 commits unless surveyRefreshCommits is 0. The installer leaves that default.
test("the cost answer says that the repository survey repeats and how to stop it", () => {
  assert.equal("surveyRefreshCommits" in mergeCodingAgent({}, { apiUrl: "" }), false);
  const cost = page.match(/<dl class="faq">[\s\S]*?<\/div>/)[0];
  for (const lang of ["ko", "en"]) assert.match(inLanguage(cost, lang), /20.*"surveyRefreshCommits": 0/);
});

test("the port commands hand the port to the installer on both systems", () => {
  const print = `printf '%s' 'echo "$HINDSIGHT_PORT"'`;
  const command = codeBlock("macPort").replace(/^curl \S+ \S+/, print);
  assert.equal(spawnSync("/bin/bash", ["-c", command], { encoding: "utf8" }).stdout.trim(), "8890");
  const install = buildCommands("win").install;
  assert.equal(codeBlock("winPort"), `$env:HINDSIGHT_PORT='8890'; ${install}; Remove-Item Env:HINDSIGHT_PORT`);
});

sandboxTest("the preview shown on the page is what the installer prints", (box) => {
  for (const file of [".claude/settings.json", ".claude.json", ".codex/config.toml", ".pi/agent/settings.json"]) {
    box.write(file, "{}");
  }
  box.installHermes("honcho");
  assert.equal(codeBlock("previewSample").trim(), box.run("bootstrap.sh", ["--dry-run"]).out.trim());
});

sandboxTest("the table of changed files covers every path in the preview", (box) => {
  box.installHermes("honcho");
  const cells = [...page.matchAll(/<td class="paths"[^>]*>(.*?)<\/td>/g)].flatMap((cell) => [...cell[1].matchAll(/<code>(.*?)<\/code>/g)]);
  const listed = cells.map(([, path]) => path.replace(/^\w+: /, ""));
  const planned = [...box.run("bootstrap.sh", ["--dry-run"]).out.matchAll(/^ {3}(~\/\S+)$/gm)].map(([, path]) => path);
  assert.ok(planned.length > 20);
  for (const path of planned) assert.ok(listed.some((entry) => path === entry || (entry.endsWith("/") && path.startsWith(entry))), path);
});

sandboxTest("the success line shown on the page is what a finished install prints", (box) => {
  assert.ok(box.run("bootstrap.sh").out.includes(`${codeBlock("doneSample")}\n`));
});

test("both systems look first, then install, then start again, and show how to delete everything", () => {
  for (const system of ["mac", "win"]) {
    const pane = page.match(new RegExp(`id="pane-${system}"[\\s\\S]*?</ol>`))[0];
    assert.deepEqual([...pane.matchAll(/<code id="(\w+)"/g)].map(([, id]) => id).filter((id) => id.startsWith(system)), [`${system}Preview`, `${system}Install`]);
  }
  assert.equal(codeBlock("macDelete"), "~/.hindsight/setup/uninstall.sh --delete-data");
  assert.match(codeBlock("winDelete"), /uninstall\.ps1" -DeleteData$/);
});

test("every text exists in Korean and in English", () => {
  for (const file of ["docs/index.html", "docs/404.html"]) {
    const body = readFileSync(join(REPO, file), "utf8").split("<body>")[1];
    const languages = [...body.matchAll(/<\w+[^>]* lang="(ko|en)"/g)].map((match) => match[1]);
    assert.ok(languages.length > 0);
    languages.forEach((language, index) => assert.equal(language, index % 2 ? "en" : "ko", `${file}: text ${index}`));
  }
});

test("every link, copy button and file on the page has a target", () => {
  const ids = [...page.matchAll(/ id="([^"]+)"/g)].map((match) => match[1]);
  assert.equal(new Set(ids).size, ids.length, "ids are unique");
  const references = [...page.matchAll(/(?:href="#|data-copy="|aria-controls="|aria-labelledby="|aria-describedby=")([^"]+)"/g)];
  for (const [, id] of references) assert.ok(ids.includes(id), id);
  for (const [, file] of page.matchAll(/(?:href|src)="(?!https?:|#|\.\/)([^"]+)"/g)) {
    assert.ok(existsSync(join(REPO, "docs", file)), file);
  }
  assert.ok(existsSync(join(REPO, "docs/share.png")));
});
