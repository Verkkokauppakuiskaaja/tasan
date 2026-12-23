import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import worker from "../worker.js";
import { localDate, normalizeHomeworkItems } from "../lib/homework.js";

const env = {
  APP_KEY: "test-key",
  CLAUDE_API_KEY: "sk-test",
  CLAUDE_MODEL: "claude-haiku-5-5",
};

const deviceContext = {
  locale: "fi_FI",
  timeZoneIdentifier: "Europe/Helsinki",
  calendarIdentifier: "gregorian",
  preferredLanguage: "fi-FI",
  measurementSystem: "metric",
  uses24HourClock: true,
  referenceDate: "2026-12-14T23:30:00+02:00",
};

const realFetch = globalThis.fetch;
let sentBody;

afterEach(() => {
  globalThis.fetch = realFetch;
  sentBody = undefined;
});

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

function post(body) {
  return worker.fetch(
    new Request("https://tasan-ai.example/extract-homework", {
      method: "POST",
      headers: { "content-type": "application/json", "x-tasan-key": env.APP_KEY },
      body: JSON.stringify(body),
    }),
    env
  );
}

test("returns homework and exams", async () => {
  mockClaude({
    items: [
      { kind: "homework", subject: "Matematiikka", description: "s. 34 tehtävät 1–3", assignedDate: "2026-12-14", dueDate: null },
      { kind: "exam", subject: "Englanti", description: "Sanakoe kappale 5", assignedDate: null, dueDate: "2026-12-16" },
    ],
  });

  const response = await post({ ocrText: "Ma 14.12. Matematiikka: kotitehtävät s. 34 teht. 1-3\nEnglanti: sanakoe ke 16.12. kpl 5", deviceContext });
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.equal(json.items.length, 2);
  assert.equal(json.items[0].subject, "Matematiikka");
  assert.equal(json.items[1].kind, "exam");
  assert.equal(json.items[1].dueDate, "2026-12-16");

  assert.equal(sentBody.output_config.format.type, "json_schema");
  assert.ok(sentBody.system.includes("homework"));
  // Local day in Helsinki, though the instant is already the 14th in UTC too.
  assert.ok(sentBody.messages[0].content.includes("localDate: 2026-12-14"));
});

test("an empty list is a valid answer", async () => {
  mockClaude({ items: [] });
  const response = await post({ ocrText: "Hyvää joulua kaikille!", deviceContext });
  assert.equal(response.status, 200);
  assert.deepEqual((await response.json()).items, []);
});

test("a refusal is an error", async () => {
  mockClaude({ items: [] }, "refusal");
  const response = await post({ ocrText: "jotain", deviceContext });
  assert.equal(response.status, 500);
  assert.equal((await response.json()).ok, false);
});

test("drops malformed items, bad dates and duplicates", () => {
  const items = normalizeHomeworkItems([
    { kind: "homework", subject: " MA ", description: "  s. 12  ", assignedDate: "2026-02-30", dueDate: "15.12." },
    { kind: "homework", subject: "MA", description: "s. 12", assignedDate: null, dueDate: null },
    { kind: "quiz", subject: null, description: "Kertaa luku 3", assignedDate: null, dueDate: "2026-12-17" },
    { kind: "homework", subject: "AI", description: "   ", assignedDate: null, dueDate: null },
  ]);
  assert.deepEqual(items, [
    { kind: "homework", subject: "MA", description: "s. 12", assignedDate: null, dueDate: null },
    { kind: "homework", subject: null, description: "Kertaa luku 3", assignedDate: null, dueDate: "2026-12-17" },
  ]);
});

test("local date follows the family's time zone", () => {
  assert.equal(localDate({ timeZoneIdentifier: "Europe/Helsinki", referenceDate: "2026-12-14T22:30:00.000Z" }), "2026-12-15");
});
