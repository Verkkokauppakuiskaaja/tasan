import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import worker from "../worker.js";
import { buildPrepPrompt, normalizePrepRequest, normalizePrepResult } from "../lib/prepSuggestions.js";
import { buildStepsPrompt, normalizeStepsRequest } from "../lib/taskSteps.js";

const env = {
  APP_KEY: "test-key",
  CLAUDE_API_KEY: "sk-test",
  CLAUDE_MODEL: "claude-haiku-5-5",
};

const realFetch = globalThis.fetch;
let sentBody;

afterEach(() => {
  globalThis.fetch = realFetch;
  sentBody = undefined;
});

function mockClaude(payload) {
  globalThis.fetch = async (url, init) => {
    assert.match(String(url), /api\.anthropic\.com\/v1\/messages/);
    sentBody = JSON.parse(init.body);
    return new Response(
      JSON.stringify({
        id: "msg_test",
        type: "message",
        role: "assistant",
        model: env.CLAUDE_MODEL,
        content: [{ type: "text", text: JSON.stringify(payload) }],
        stop_reason: "end_turn",
        usage: { input_tokens: 10, output_tokens: 10 },
      }),
      { status: 200, headers: { "content-type": "application/json" } }
    );
  };
}

function post(body, key = env.APP_KEY) {
  return worker.fetch(
    new Request("https://tasan-ai.example/suggest-prep", {
      method: "POST",
      headers: { "content-type": "application/json", "x-tasan-key": key },
      body: JSON.stringify(body),
    }),
    env
  );
}

const body = {
  language: "fi",
  today: "2026-12-24",
  events: [
    {
      id: "A1",
      title: "Rantaloma Kanarialla",
      date: "2027-01-20",
      daysLeft: 27,
      area: "Juhlapyhät",
      child: { label: "Lapsi 1", age: 8, clothingSize: "128", shoeSize: "32" },
    },
    { id: "B2", title: "Synttärit", date: "2027-01-03", time: "14:00", daysLeft: 10 },
  ],
  memory: [
    { kind: "diet", about: "Lapsi 1", text: "Pähkinäallergia" },
    { kind: "routine", about: "Lapsi 1", text: "Uinti torstaisin klo 17.00" },
  ],
  existing: ["Pakkaa matkalaukut"],
};

test("suggest-prep returns preparation tasks for known events only", async () => {
  mockClaude({
    suggestions: [
      { eventId: "A1", title: "Osta uimapuku (koko 128)", detail: "Viime kesän uimapuku on todennäköisesti pieni.", daysBefore: 10, reason: "Lapsi on kasvanut" },
      { eventId: "A1", title: "Ilmoita uintiin poissaolosta", detail: null, daysBefore: 50, reason: "Uinti torstaisin" },
      { eventId: "A1", title: "Kolmas idea", detail: null, daysBefore: 3, reason: "x" },
      { eventId: "ZZ", title: "Tuntematon", detail: null, daysBefore: 1, reason: "x" },
      { eventId: "B2", title: "Pähkinättömät tarjottavat", detail: null, daysBefore: -4, reason: "Allergia" },
    ],
  });

  const response = await post(body);
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.deepEqual(json.suggestions.map((item) => [item.eventId, item.title, item.daysBefore]), [
    ["A1", "Osta uimapuku (koko 128)", 10],
    ["A1", "Ilmoita uintiin poissaolosta", 27],
    ["B2", "Pähkinättömät tarjottavat", 0],
  ]);
  assert.equal(sentBody.output_config.format.type, "json_schema");
  const user = sentBody.messages[0].content;
  assert.ok(user.includes("clothing size 128"));
  assert.ok(user.includes("[diet] Lapsi 1: Pähkinäallergia"));
  assert.ok(user.includes("Pakkaa matkalaukut"));
});

test("suggest-prep rejects bad requests before calling Claude", async () => {
  globalThis.fetch = async () => assert.fail("Claude must not be called");
  assert.equal((await post(body, "wrong")).status, 401);
  assert.equal((await post({ events: [] })).status, 400);
  assert.equal((await post({ events: [{ id: "", title: "x" }] })).status, 400);
  const getResponse = await worker.fetch(new Request("https://tasan-ai.example/suggest-prep"), env);
  assert.equal(getResponse.status, 405);
});

test("normalizePrepRequest limits what is sent", () => {
  const request = normalizePrepRequest({
    language: "de",
    events: Array.from({ length: 9 }, (_, index) => ({ id: `E${index}`, title: `Event ${index}`, daysLeft: 5 })),
    memory: [{ kind: "nonsense", text: "Jotain" }, { text: "" }],
  });
  assert.equal(request.events.length, 6);
  assert.equal(request.language, "fi");
  assert.deepEqual(request.memory, [{ kind: "other", about: "", text: "Jotain" }]);
  assert.ok(buildPrepPrompt(request).includes("Write titles, details and reasons in Finnish."));
  assert.deepEqual(normalizePrepResult({ suggestions: "nope" }, request), { suggestions: [] });
});

test("split-task passes the family memory to Claude", () => {
  const request = normalizeStepsRequest({
    task: { title: "Leivo synttärikakku" },
    recipient: { style: "brief" },
    memory: ["Lapsi 1: Pähkinäallergia", "", 5],
  });
  assert.deepEqual(request.memory, ["Lapsi 1: Pähkinäallergia"]);
  assert.ok(buildStepsPrompt(request).includes("- Lapsi 1: Pähkinäallergia"));
});
