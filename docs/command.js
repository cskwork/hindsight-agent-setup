// Builds the install commands shown on the page. No page access here: see site.js.

const RAW = "https://raw.githubusercontent.com/cskwork/hindsight-agent-setup/main";

export const AGENTS = ["claude-code", "codex", "hermes", "pi"];
export const DEFAULTS = { agents: AGENTS, webUi: true, claudeFallback: true, keepActionsOut: false, bank: "" };

const BANK_NAME = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;

/** Which option is not usable yet: "agents", "bank" or null. */
export function findProblem({ agents, bank }) {
  if (agents.length === 0) return "agents";
  if (bank && !BANK_NAME.test(bank)) return "bank";
  return null;
}

/** Only options that differ from the installer's defaults, as environment variables. */
function environment({ agents, webUi, claudeFallback, keepActionsOut, bank }) {
  const variables = [];
  if (agents.length < AGENTS.length) variables.push(["HINDSIGHT_AGENTS", agents.join(" ")]);
  if (!webUi) variables.push(["HINDSIGHT_UI", "0"]);
  if (!claudeFallback) variables.push(["HINDSIGHT_FALLBACK_MODEL", "none"]);
  if (keepActionsOut) variables.push(["HINDSIGHT_RETAIN_ACTIONS", "0"]);
  if (bank) variables.push(["HINDSIGHT_BANK", bank]);
  return variables;
}

function macCommand(variables, dryRun) {
  const assignments = variables.map(([name, value]) => `${name}="${value}" `).join("");
  return `curl -fsSL ${RAW}/bootstrap.sh | ${assignments}bash${dryRun ? " -s -- --dry-run" : ""}`;
}

/** PowerShell keeps variables for the whole window, so the command removes what it sets. */
function windowsCommand(variables, dryRun) {
  const all = dryRun ? [...variables, ["HINDSIGHT_DRY_RUN", "1"]] : variables;
  const run = `irm ${RAW}/bootstrap.ps1 | iex`;
  if (all.length === 0) return run;
  const set = all.map(([name, value]) => `$env:${name}='${value}'`).join("; ");
  const remove = `Remove-Item ${all.map(([name]) => `Env:${name}`).join(", ")}`;
  return `${set}; ${run}; ${remove}`;
}

/** @param {"mac" | "win"} system */
export function buildCommands(system, options = DEFAULTS) {
  const command = system === "win" ? windowsCommand : macCommand;
  const variables = environment(options);
  return { preview: command(variables, true), install: command(variables, false) };
}
