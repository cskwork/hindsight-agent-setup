// Rules shared by the macOS/Linux and Windows installers. No I/O here: see settings-cli.mjs.

const DEFAULT_MODEL = "gpt-5.4-mini";
const DEFAULT_BANK = "agents";

const isObject = (value) => typeof value === "object" && value !== null && !Array.isArray(value);

function modelVersion(slug) {
  const match = slug.match(/gpt-(\d+)(?:\.(\d+))?/);
  return match ? [Number(match[1]), Number(match[2] ?? 0)] : [0, 0];
}

/** Cheapest family first: the newest *luna*, then the newest *mini*. */
export function pickModel(slugs) {
  const newest = (family) =>
    slugs
      .filter((slug) => slug.includes(family))
      .sort((a, b) => {
        const [majorA, minorA] = modelVersion(a);
        const [majorB, minorB] = modelVersion(b);
        return majorB - majorA || minorB - minorA;
      })[0];
  return newest("luna") ?? newest("mini") ?? DEFAULT_MODEL;
}

/** Model slugs from a Codex models_cache.json; an unexpected shape yields none. */
export function modelSlugs(cache) {
  const models = isObject(cache) && Array.isArray(cache.models) ? cache.models : [];
  return models.map((model) => model?.slug).filter((slug) => typeof slug === "string");
}

/**
 * Settings for Claude Code, Codex and Pi. Only the server address is always ours.
 * A bank the user already chose, or one bank per project, stays unless HINDSIGHT_BANK is set, and
 * so does the choice about commands and paths unless HINDSIGHT_RETAIN_ACTIONS ("0" or "1") is set.
 */
export function mergeCodingAgent(existing, { apiUrl, bank, retainActions }) {
  const merged = { ...existing, serverMode: "self-hosted", apiUrl };
  if (retainActions) merged.retainActions = retainActions === "1";
  if (bank) {
    merged.bankId = bank;
    delete merged.dynamicBankId;
  } else if (!usesBankPerProject(merged)) {
    merged.bankId ||= DEFAULT_BANK;
  }
  return merged;
}

/** Settings for Hermes. */
export function mergeHermes(existing, { apiUrl, bank }) {
  return {
    ...existing,
    mode: "local_external",
    api_url: apiUrl,
    bank_id: bank || existing.bank_id || DEFAULT_BANK,
  };
}

function usesBankPerProject(settings) {
  if (typeof settings.dynamicBankId === "boolean") return settings.dynamicBankId;
  return !settings.bankId && Boolean(settings.bankIdTemplate);
}

/** The bank a merged file uses, in words for the plan. */
export function describeBank(settings) {
  return usesBankPerProject(settings) ? "one per project" : settings.bankId ?? settings.bank_id;
}

/** Whether commands, paths and search terms are saved with a conversation, in words for the plan. */
export function describeActions(settings) {
  return settings.retainActions === false ? "left out" : "sent";
}

/**
 * Parses an agent's JSON settings. The upstream installer treats a file it cannot parse as empty
 * and then overwrites it, so anything but a plain object must stop the install first.
 */
export function parseSettings(text) {
  if (text.trim() === "") return {};
  const parsed = JSON.parse(text);
  if (!isObject(parsed)) throw new SyntaxError("expected a JSON object");
  return parsed;
}
