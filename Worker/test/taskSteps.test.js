import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import worker from "../worker.js";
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

// Stands in for api.anthropic.com and returns the given model reply.
function mockClaude(payload, stopReason = "end_turn") {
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
        stop_reason: stopReason,
        usage: { input_tokens: 10, output_tokens: 10 },
      }),
      { status: 200, headers: { "content-type": "application/json" } }
    );
  };
}

function post(body, key = env.APP_KEY) {
  return worker.fetch(
    new Request("https://tasan-ai.example/split-task", {
      method: "POST",
      headers: { "content-type": "application/json", "x-tasan-key": key },
      body: JSON.stringify(body),
    }),
    env
  );
}

const body = {
  task: { title: "Talvikengät Liisalle", child: "Liisa", eventDate: "2026-12-30", area: "Vaatteet ja varusteet" },
  recipient: { name: "Isä", style: "detailed", notes: "Ei tiedä kokoja ulkoa" },
  from: "Äiti",
  language: "fi",
  today: "2026-12-23",
};

test("split-task needs the app key", async () => {
  assert.equal((await post(body, "wrong")).status, 401);
});

test("split-task returns cleaned steps and a message in the receiver's style", async () => {
  mockClaude({
    steps: [
      { title: "Tarkista Liisan kenkäkoko", detail: "Mittaa jalka tai katso nykyisten kenkien pohjasta." },
      { title: "  ", detail: null },
      { title: "Osta talvikengät", detail: "" },
    ],
    message: "Kiitos kun otat tämän!",
  });
  const response = await post(body);
  const json = await response.json();
  assert.equal(response.status, 200, JSON.stringify(json));
  assert.deepEqual(json.steps, [
    { title: "Tarkista Liisan kenkäkoko", detail: "Mittaa jalka tai katso nykyisten kenkien pohjasta." },
    { title: "Osta talvikengät", detail: null },
  ]);
  assert.equal(json.message, "Kiitos kun otat tämän!");
  assert.equal(sentBody.output_config.format.type, "json_schema");
  const prompt = sentBody.messages[0].content;
  assert.ok(prompt.includes("Write everything in Finnish."));
  assert.ok(prompt.includes("Detailed:"));
  assert.ok(prompt.includes("Ei tiedä kokoja ulkoa"));
});

test("split-task without a title is a bad request", async () => {
  const response = await post({ ...body, task: { title: " " } });
  assert.equal(response.status, 400);
});

test("unknown style and language fall back to brief Finnish", () => {
  const request = normalizeStepsRequest({ task: { title: "x" }, recipient: { style: "shouty" }, language: "de" });
  assert.equal(request.recipient.style, "brief");
  assert.equal(request.language, "fi");
  assert.ok(buildStepsPrompt(request).includes("Brief:"));
});

test("no steps is an error", async () => {
  mockClaude({ steps: [], message: "" });
  const response = await post(body);
  assert.equal(response.status, 500);
  assert.equal((await response.json()).ok, false);
});
