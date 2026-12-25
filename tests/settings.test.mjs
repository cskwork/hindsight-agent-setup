import assert from "node:assert/strict";
import { test } from "node:test";
import { describeActions, describeBank, mergeCodingAgent, mergeHermes, modelSlugs, parseSettings, pickModel } from "../lib/settings.mjs";

const server = { apiUrl: "http://127.0.0.1:8888" };

test("the newest luna model wins over a newer mini", () => {
  assert.equal(pickModel(["gpt-5.4-mini", "gpt-5.6-luna", "gpt-5.5-luna", "gpt-6-mini"]), "gpt-5.6-luna");
});

test("versions compare as numbers, so 5.10 is newer than 5.9", () => {
  assert.equal(pickModel(["gpt-5.9-mini", "gpt-5.10-mini"]), "gpt-5.10-mini");
});

test("no cheap model on the plan falls back to a known one", () => {
  assert.equal(pickModel(["gpt-6-sol"]), "gpt-5.4-mini");
  assert.equal(pickModel([]), "gpt-5.4-mini");
});

test("an unexpected model cache yields no models", () => {
  for (const cache of [null, [], {}, { models: "x" }, { models: [null, {}, { slug: 1 }] }]) {
    assert.deepEqual(modelSlugs(cache), []);
  }
});

test("a first install uses the shared bank", () => {
  assert.deepEqual(mergeCodingAgent({}, server), {
    serverMode: "self-hosted",
    apiUrl: server.apiUrl,
    bankId: "agents",
  });
});

test("a re-install keeps the approved projects and one bank per project", () => {
  const existing = { apiUrl: "http://127.0.0.1:1", optInOnly: true, optInPaths: ["~/work"], dynamicBankId: true };
  const merged = mergeCodingAgent(existing, server);
  assert.deepEqual(merged, { ...existing, serverMode: "self-hosted", apiUrl: server.apiUrl });
  assert.equal(describeBank(merged), "one per project");
});

test("a re-install keeps the bank already in use", () => {
  assert.equal(mergeCodingAgent({ bankId: "mine" }, server).bankId, "mine");
  assert.equal(mergeHermes({ bank_id: "mine" }, server).bank_id, "mine");
});

test("naming a bank replaces one bank per project", () => {
  const merged = mergeCodingAgent({ dynamicBankId: true }, { ...server, bank: "team" });
  assert.equal(describeBank(merged), "team");
  assert.equal("dynamicBankId" in merged, false);
});

test("commands and paths stay as the user chose until the installer is told otherwise", () => {
  assert.equal("retainActions" in mergeCodingAgent({}, server), false);
  assert.equal(mergeCodingAgent({ retainActions: false }, server).retainActions, false);
  assert.equal(mergeCodingAgent({}, { ...server, retainActions: "0" }).retainActions, false);
  assert.equal(mergeCodingAgent({ retainActions: false }, { ...server, retainActions: "1" }).retainActions, true);
  assert.equal(describeActions({}), "sent");
  assert.equal(describeActions({ retainActions: false }), "left out");
});

test("Hermes keeps its own settings", () => {
  assert.deepEqual(mergeHermes({ recall_limit: 3 }, server), {
    recall_limit: 3,
    mode: "local_external",
    api_url: server.apiUrl,
    bank_id: "agents",
  });
});

test("only a plain JSON object counts as settings", () => {
  assert.deepEqual(parseSettings(" \n"), {});
  for (const text of ["{", "[]", "null", '{"a":1} // note', '\uFEFF{"a":1}']) {
    assert.throws(() => parseSettings(text), SyntaxError);
  }
});
