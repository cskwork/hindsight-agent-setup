import { AGENTS, DEFAULTS, buildCommands, findProblem } from "./command.js";

const root = document.documentElement;
const live = document.getElementById("live");
const store = {
  get: (key) => { try { return localStorage.getItem(key); } catch { return null; } },
  set: (key, value) => { try { localStorage.setItem(key, value); } catch { /* private window */ } },
};
/** The text for the current language out of an element that holds both. */
const say = (key) => { live.textContent = live.dataset[`${key}${root.lang === "en" ? "En" : "Ko"}`]; };

// Language. The inline script in <head> has already chosen one; both texts are in the page.
const languageButtons = [...document.querySelectorAll("[data-lang]")];
function showLanguage(lang) {
  root.lang = lang;
  document.title = root.dataset[lang === "en" ? "titleEn" : "titleKo"];
  languageButtons.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.lang === lang)));
}
languageButtons.forEach((button) => button.addEventListener("click", () => {
  store.set("lang", button.dataset.lang);
  showLanguage(button.dataset.lang);
  const url = new URL(location.href);
  if (url.searchParams.has("lang")) {
    url.searchParams.set("lang", button.dataset.lang);
    history.replaceState(null, "", url);
  }
}));
showLanguage(root.lang);

// Tabs: who installs, and on which system.
const tabs = [...document.querySelectorAll('[role="tab"]')];
function selectTab(tab, { focus = false } = {}) {
  for (const other of tabs) {
    const selected = other === tab;
    other.setAttribute("aria-selected", String(selected));
    other.tabIndex = selected ? 0 : -1;
    document.getElementById(other.getAttribute("aria-controls")).hidden = !selected;
  }
  const byHand = tab.dataset.tab !== "agent";
  document.getElementById("options").hidden = !byHand;
  if (byHand) selectSystem(tab.dataset.tab);
  store.set("tab", tab.id);
  if (focus) tab.focus();
}
tabs.forEach((tab, index) => {
  tab.addEventListener("click", () => selectTab(tab));
  tab.addEventListener("keydown", (event) => {
    const target = {
      ArrowRight: (index + 1) % tabs.length,
      ArrowLeft: (index - 1 + tabs.length) % tabs.length,
      Home: 0,
      End: tabs.length - 1,
    }[event.key];
    if (target === undefined) return;
    event.preventDefault();
    selectTab(tabs[target], { focus: true });
  });
});
// Links that open the commands for this computer, some with an option already chosen.
document.querySelectorAll("[data-open-direct]").forEach((link) => link.addEventListener("click", () => {
  selectTab(document.getElementById(isWindows ? "tab-win" : "tab-mac"));
  if (!link.dataset.choose) return;
  form.elements[link.dataset.choose].checked = true;
  updateCommands();
}));

// System: shows the macOS/Linux or the Windows commands under "Undo".
const systemButtons = [...document.querySelectorAll("[data-system]")];
function selectSystem(system) {
  root.dataset.os = system;
  systemButtons.forEach((button) => button.setAttribute("aria-pressed", String(button.dataset.system === system)));
}
systemButtons.forEach((button) => button.addEventListener("click", () => selectSystem(button.dataset.system)));

const isWindows = /Windows/.test(navigator.userAgent);
selectSystem(isWindows ? "win" : "mac");
selectTab(tabs.find((tab) => tab.id === store.get("tab")) ?? tabs[0]);

// Options: rewrite the preview and install commands as they change.
const form = document.getElementById("options");
const output = {
  mac: { preview: document.getElementById("macPreview"), install: document.getElementById("macInstall") },
  win: { preview: document.getElementById("winPreview"), install: document.getElementById("winInstall") },
};
function readOptions() {
  return {
    agents: AGENTS.filter((agent) => form.elements[agent].checked),
    webUi: form.elements.webUi.checked,
    claudeFallback: form.elements.claudeFallback.checked,
    keepActionsOut: form.elements.keepActionsOut.checked,
    bank: form.elements.bank.value.trim(),
  };
}
/** Puts the choices of the last visit back. Anything unexpected in the storage is ignored. */
function restoreOptions() {
  let saved;
  try { saved = JSON.parse(store.get("options")); } catch { return; }
  if (!Array.isArray(saved?.agents)) return;
  const options = { ...DEFAULTS, ...saved, bank: String(saved.bank ?? "") };
  if (findProblem({ ...options, agents: AGENTS.filter((agent) => options.agents.includes(agent)) })) return;
  for (const agent of AGENTS) form.elements[agent].checked = options.agents.includes(agent);
  for (const name of ["webUi", "claudeFallback", "keepActionsOut"]) form.elements[name].checked = options[name] === true;
  form.elements.bank.value = options.bank;
}
function updateCommands() {
  const options = readOptions();
  const problem = findProblem(options);
  document.getElementById("agentsError").hidden = problem !== "agents";
  document.getElementById("bankError").hidden = problem !== "bank";
  form.elements.bank.setAttribute("aria-invalid", String(problem === "bank"));
  document.querySelectorAll("[data-needs-options]").forEach((step) => {
    step.classList.toggle("off", problem !== null);
    step.querySelector(".copy").disabled = problem !== null;
  });
  document.querySelectorAll("[data-needs-ui]").forEach((text) => { text.hidden = !options.webUi; });
  if (problem) return;
  store.set("options", JSON.stringify(options));
  for (const [system, boxes] of Object.entries(output)) {
    const commands = buildCommands(system, options);
    boxes.preview.textContent = commands.preview;
    boxes.install.textContent = commands.install;
  }
}
form.addEventListener("input", updateCommands);
form.addEventListener("submit", (event) => event.preventDefault());
restoreOptions();
updateCommands();

// Menu: marks the part of the page in view.
const menu = new Map([...document.querySelectorAll(".links a")].map((link) => [link.hash.slice(1), link]));
const parts = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) {
    const link = menu.get(target.id === "preview" ? "install" : target.id);
    if (isIntersecting) menu.forEach((other) => { if (other === link) other.setAttribute("aria-current", "true"); else other.removeAttribute("aria-current"); });
  }
}, { rootMargin: "-25% 0px -70% 0px" });
document.querySelectorAll("main > *").forEach((part) => parts.observe(part));

// The example is long, so a phone starts with it folded.
if (matchMedia("(max-width: 640px)").matches) document.getElementById("sample").open = false;

// Copy buttons.
async function copyText(text) {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const area = document.createElement("textarea");
    area.value = text;
    area.readOnly = true;
    area.className = "sr";
    document.body.append(area);
    area.select();
    const copied = document.execCommand("copy");
    area.remove();
    return copied;
  }
}
const resetTimers = new WeakMap();
document.querySelectorAll(".copy").forEach((button) => button.addEventListener("click", async () => {
  const source = document.getElementById(button.dataset.copy);
  const copied = await copyText(source.textContent.trim());
  if (!copied) getSelection().selectAllChildren(source);
  button.dataset.state = copied ? "copied" : "failed";
  button.focus();
  say(copied ? "copied" : "failed");
  clearTimeout(resetTimers.get(button));
  resetTimers.set(button, setTimeout(() => { delete button.dataset.state; live.textContent = ""; }, 1800));
}));
