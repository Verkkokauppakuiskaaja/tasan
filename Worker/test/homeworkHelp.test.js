import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import worker from "../worker.js";
import { normalizeHelp, normalizeHelpRequest } from "../lib/homeworkHelp.js";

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
  referenceDate: "2026-12-14T10:00:00+02:00",
  appLanguage: "sv",
};

const realFetch = globalThis.fetch;
let sentBody;

afterEach(() => {
  globalThis.fetch = realFetch;
  sentBody = undefined;
});

function mockClaude(payload) {
  globalThis.fetch = async (url, init) => {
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

function post(body) {
  return worker.fetch(
    new Request("https://tasan-ai.example/homework-help", {
      method: "POST",
      headers: { "content-type": "application/json", "x-tasan-key": env.APP_KEY },
      body: JSON.stringify(body),
    }),
    env
  );
}

test("helps with an exam in the app's language", async () => {
  mockClaude({
    summary: "Ordprov om kapitel 5.",
    parentTips: ["Fråga orden högt.", " "],
    studyPlan: [
      { dayOffset: 1, task: "Repetera hälften av orden." },
      { dayOffset: 0, task: "Läs igenom orden." },
      { dayOffset: 5, task: "Utanför." },
    ],
    practiceQuestions: ["Vad heter katt på engelska?"],
  });

  const response = await post({
    homework: { kind: "exam", subject: "Englanti", text: "Sanakoe kappale 5", daysLeft: 2, grade: 4 },
    deviceContext,
  });
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.equal(json.help.summary, "Ordprov om kapitel 5.");
  assert.deepEqual(json.help.parentTips, ["Fråga orden högt."]);
  assert.deepEqual(json.help.studyPlan.map((step) => step.dayOffset), [0, 1]);
  const prompt = sentBody.messages[0].content;
  assert.ok(prompt.includes("language: Swedish"));
  assert.ok(prompt.includes("grade: 4"));
  assert.ok(prompt.includes("daysLeft: 2"));
});

test("needs the homework text", async () => {
  const response = await post({ homework: { kind: "homework", text: "  " }, deviceContext });
  assert.equal(response.status, 400);
});

test("homework gets no study plan", () => {
  const request = normalizeHelpRequest({ homework: { kind: "homework", text: "s. 34", daysLeft: 3 } });
  const help = normalizeHelp({ summary: "Tehtävät kirjasta.", parentTips: [], studyPlan: [{ dayOffset: 0, task: "x" }], practiceQuestions: [] }, request);
  assert.deepEqual(help.studyPlan, []);
});

test("grade and days are optional and bounded", () => {
  const request = normalizeHelpRequest({ homework: { kind: "quiz", text: "Kertaa", daysLeft: 400, grade: "3B" } });
  assert.deepEqual(request, { kind: "homework", subject: null, text: "Kertaa", daysLeft: 60, grade: null });
});
