import assert from "node:assert/strict";
import { afterEach, test } from "node:test";

import worker from "../worker.js";
import { cleanTime, normalizeItems, normalizeItemsRequest } from "../lib/items.js";
import { normalizeLessons } from "../lib/timetable.js";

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

function post(path, body, key = env.APP_KEY) {
  return worker.fetch(
    new Request(`https://tasan-ai.example${path}`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-tasan-key": key },
      body: JSON.stringify(body),
    }),
    env
  );
}

test("a spoken note becomes an event, a task and shopping", async () => {
  mockClaude({
    events: [
      { title: "Eetun synttärit", date: "2026-12-19", startTime: "14:00", endTime: null, location: null, notes: null, areaKind: "parties", preparation: "Osta lahja", person: "Eetu" },
    ],
    tasks: [
      { title: "Palauta lupalappu", dueDate: "2026-12-18", dueTime: null, notes: null, areaKind: "school", person: "@me" },
      { title: "  ", dueDate: null, dueTime: null, notes: null, areaKind: "other", person: null },
    ],
    shopping: ["maito", "leipä 2", "Maito", ""],
  });

  const response = await post("/extract-items", {
    ocrText: "eetun synttärit lauantaina kahdelta pitää ostaa lahja ja muista palauttaa lupalappu perjantaina ja kaupasta maitoa ja kaksi leipää",
    source: "voice",
    deviceContext,
  });
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.equal(json.events.length, 1);
  assert.equal(json.events[0].startTime, "14:00");
  assert.equal(json.events[0].person, "Eetu");
  assert.deepEqual(json.tasks.map((task) => task.title), ["Palauta lupalappu"]);
  assert.equal(json.tasks[0].person, "@me");
  assert.deepEqual(json.shopping, ["maito", "leipä 2"]);

  assert.equal(sentBody.output_config.format.type, "json_schema");
  const user = sentBody.messages[0].content;
  assert.ok(user.includes("localDate: 2026-12-14"));
  assert.ok(user.includes("localWeekday: Monday"));
  assert.ok(user.includes("spoken note"));
  assert.ok(!user.includes("read separately"));
});

test("a photo asks only for tasks and shopping, events come from /extract-event", async () => {
  mockClaude({
    events: [{ title: "Should be dropped", date: null, startTime: null, endTime: null, location: null, notes: null, areaKind: "other", preparation: null, person: null }],
    tasks: [{ title: "Maksa leirimaksu", dueDate: "2026-12-31", dueTime: null, notes: "45 €", areaKind: "hobbies", person: null }],
    shopping: [],
  });

  const response = await post("/extract-items", {
    ocrText: "Leirimaksu 45 € maksetaan 31.12. mennessä.",
    source: "photo",
    kinds: ["tasks", "shopping"],
    deviceContext,
  });
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.deepEqual(json.events, []);
  assert.equal(json.tasks[0].areaKind, "hobbies");
  assert.ok(sentBody.messages[0].content.includes("read separately"));
});

test("extract-items rejects bad requests before calling Claude", async () => {
  globalThis.fetch = async () => assert.fail("Claude must not be called");

  assert.equal((await post("/extract-items", { ocrText: "maitoa", deviceContext }, "wrong")).status, 401);
  assert.equal((await post("/extract-items", { ocrText: "", deviceContext })).status, 400);
  assert.equal((await post("/extract-items", { ocrText: "maitoa", kinds: ["gifts"], deviceContext })).status, 400);
  assert.equal((await post("/extract-items", { ocrText: "x".repeat(10001), deviceContext })).status, 413);
  const getResponse = await worker.fetch(new Request("https://tasan-ai.example/extract-items"), env);
  assert.equal(getResponse.status, 405);
});

test("a spoken note can tell Tasan! something to remember", async () => {
  mockClaude({
    events: [],
    tasks: [],
    shopping: [],
    facts: [
      { kind: "diet", text: "Pähkinäallergia", person: "Eetu" },
      { kind: "gift", text: "Mummo toivoo aina kukkia", person: null },
      { kind: "diet", text: "pähkinäallergia", person: "Eetu" },
      { kind: "routine", text: " ", person: null },
    ],
  });

  const response = await post("/extract-items", {
    ocrText: "muista että eetu on allerginen pähkinöille ja mummo toivoo aina kukkia",
    source: "voice",
    kinds: ["events", "tasks", "shopping", "facts"],
    deviceContext,
  });
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.deepEqual(json.facts, [
    { kind: "diet", text: "Pähkinäallergia", person: "Eetu" },
    { kind: "other", text: "Mummo toivoo aina kukkia", person: null },
  ]);
  assert.ok(!sentBody.messages[0].content.includes("empty facts list"));
});

test("older apps that do not ask for facts get none", async () => {
  mockClaude({ events: [], tasks: [], shopping: ["maito"], facts: [{ kind: "diet", text: "Kasvissyöjä", person: null }] });
  const response = await post("/extract-items", { ocrText: "maitoa", source: "voice", kinds: ["events", "tasks", "shopping"], deviceContext });
  const json = await response.json();
  assert.deepEqual(json.facts, []);
  assert.ok(sentBody.messages[0].content.includes("empty facts list"));
});

test("normalizeItemsRequest keeps the kinds in a fixed order", () => {
  assert.deepEqual(normalizeItemsRequest({ kinds: ["shopping", "tasks"] }), { source: "text", kinds: ["tasks", "shopping"] });
  assert.deepEqual(normalizeItemsRequest({ source: "voice" }).kinds, ["events", "tasks", "shopping"]);
  assert.deepEqual(normalizeItemsRequest({ kinds: ["facts", "events"] }).kinds, ["events", "facts"]);
  assert.throws(() => normalizeItemsRequest({ kinds: [] }));
});

test("normalizeItems drops bad dates, times and areas", () => {
  const result = normalizeItems({
    events: [{ title: "Hammaslääkäri", date: "2026-02-30", startTime: "9.30", endTime: "25:00", areaKind: "dentist" }],
    tasks: [{ title: "Soita", dueDate: "2026-12-20", dueTime: "7:05" }, { title: "Soita", dueDate: "2026-12-20" }],
    shopping: "maito",
  });
  assert.equal(result.events[0].date, null);
  assert.equal(result.events[0].startTime, "09:30");
  assert.equal(result.events[0].endTime, null);
  assert.equal(result.events[0].areaKind, null);
  assert.equal(result.tasks.length, 1);
  assert.equal(result.tasks[0].dueTime, "07:05");
  assert.deepEqual(result.shopping, []);
  assert.equal(cleanTime("24:00"), null);
});

test("a timetable photo becomes lessons", async () => {
  mockClaude({
    lessons: [
      { weekday: 2, startTime: "08:15", endTime: "09:00", subject: "EN", room: "A12" },
      { weekday: 1, startTime: "09:00", endTime: "09:45", subject: "ÄI", room: null },
      { weekday: 1, startTime: "08:15", endTime: "09:00", subject: "MA", room: null },
      { weekday: 1, startTime: "08:15", endTime: "09:00", subject: "ma", room: null },
      { weekday: 9, startTime: "08:15", endTime: "09:00", subject: "LI", room: null },
    ],
  });

  const ocrText = [
    "x=0.20 y=0.05 w=0.05 h=0.02 | ma",
    "x=0.40 y=0.05 w=0.05 h=0.02 | ti",
    "x=0.02 y=0.10 w=0.12 h=0.02 | 8.15-9.00",
    "x=0.20 y=0.10 w=0.05 h=0.02 | MA",
    "x=0.40 y=0.10 w=0.05 h=0.02 | EN A12",
  ].join("\n");
  const response = await post("/extract-timetable", { ocrText, deviceContext });
  const json = await response.json();

  assert.equal(response.status, 200, JSON.stringify(json));
  assert.deepEqual(json.lessons.map((lesson) => [lesson.weekday, lesson.subject]), [[1, "MA"], [1, "ÄI"], [2, "EN"]]);
  assert.equal(json.lessons[2].room, "A12");
  assert.ok(sentBody.system.includes("timetable"));
  assert.ok(sentBody.messages[0].content.includes("x=0.20 y=0.10"));
});

test("normalizeLessons keeps untimed lessons in order and drops impossible end times", () => {
  const lessons = normalizeLessons([
    { weekday: 3, startTime: null, endTime: "10:00", subject: "MU", room: null },
    { weekday: 3, startTime: null, endTime: null, subject: "KU", room: null },
    { weekday: 3, startTime: "10:00", endTime: "09:00", subject: "LI", room: null },
  ]);
  assert.deepEqual(lessons.map((lesson) => lesson.subject), ["LI", "MU", "KU"]);
  assert.equal(lessons[0].endTime, null);
  assert.equal(lessons[1].endTime, null);
});

test("health lists the new readers", async () => {
  const json = await (await worker.fetch(new Request("https://tasan-ai.example/health"), env)).json();
  assert.equal(json.itemsPromptVersion, "tasan-items-1.1.0");
  assert.equal(json.timetablePromptVersion, "tasan-timetable-1.0.0");
});
