// File access for settings.mjs, called by install.sh and install.ps1.
//   check <file...>                                    lists files that are not plain JSON, exit 1 if any
//   pick-model <models_cache.json...>                  prints the memory model
//   bank  <coding-agent|hermes> <file> <url> [bank]    prints the bank a merge would use
//   merge <coding-agent|hermes> <file> <url> [bank]    merges, writes, and prints the bank
import { existsSync, mkdirSync, readFileSync, realpathSync, renameSync, statSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { describeBank, mergeCodingAgent, mergeHermes, modelSlugs, parseSettings, pickModel } from "./settings.mjs";

const MERGE = { "coding-agent": mergeCodingAgent, hermes: mergeHermes };

function readSettings(path) {
  return existsSync(path) ? parseSettings(readFileSync(path, "utf8")) : {};
}

/** Replaces the file in one step, keeps its permissions, and follows a dotfiles symlink. */
function writeSettings(path, settings) {
  mkdirSync(dirname(path), { recursive: true });
  const target = existsSync(path) ? realpathSync(path) : path;
  const mode = existsSync(target) ? statSync(target).mode & 0o777 : 0o600;
  const temporary = `${target}.tmp-${process.pid}`;
  writeFileSync(temporary, `${JSON.stringify(settings, null, 2)}\n`, { mode });
  renameSync(temporary, target);
}

function isBroken(path) {
  try {
    readSettings(path);
    return false;
  } catch {
    return true;
  }
}

function pickFromCaches(paths) {
  for (const path of paths) {
    try {
      const slugs = modelSlugs(JSON.parse(readFileSync(path, "utf8")));
      if (slugs.length) return pickModel(slugs);
    } catch {
      // Missing or unreadable cache: try the next one.
    }
  }
  return pickModel([]);
}

const [command, ...args] = process.argv.slice(2);
switch (command) {
  case "check": {
    const broken = args.filter(isBroken);
    broken.forEach((path) => console.log(path));
    process.exitCode = broken.length ? 1 : 0;
    break;
  }
  case "pick-model":
    console.log(pickFromCaches(args));
    break;
  case "bank":
  case "merge": {
    const [kind, path, apiUrl, bank] = args;
    const merged = MERGE[kind](readSettings(path), { apiUrl, bank });
    if (command === "merge") writeSettings(path, merged);
    console.log(describeBank(merged));
    break;
  }
  default:
    console.error(`unknown command: ${command}`);
    process.exitCode = 2;
}
