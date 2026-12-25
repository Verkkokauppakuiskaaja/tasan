import test from "node:test";
import assert from "node:assert/strict";

import { normalizeISODateTime } from "../lib/dateParser.js";

const zone = "Europe/Helsinki";
const christmasDay = "2026-12-25T14:43:00+02:00";

function localDay(result) {
  return new Date(result.instantMilliseconds).toLocaleDateString("sv-SE", { timeZone: zone });
}

function inferred(value, isAllDay, referenceDate, extra = {}) {
  return normalizeISODateTime(value, zone, isAllDay, {
    yearIsExplicit: false,
    referenceDate,
    ...extra,
  });
}

test("a holiday that started days ago stays in this year", () => {
  const start = inferred("2026-12-19", true, christmasDay);
  assert.equal(localDay(start), "2026-12-19");
});

test("a recent date stays in last year in early January", () => {
  const start = inferred("2027-12-19", true, "2027-01-03T09:00:00+02:00");
  assert.equal(localDay(start), "2026-12-19");
});

test("the end of an ongoing holiday follows its start", () => {
  const start = inferred("2026-12-19", true, christmasDay);
  const end = inferred("2026-01-06", true, christmasDay, {
    minimumInstantMilliseconds: start.instantMilliseconds,
  });
  assert.equal(localDay(end), "2027-01-06");
});

test("an upcoming date without a year is the next one", () => {
  const start = inferred("2026-01-07T08:00:00", false, christmasDay);
  assert.equal(localDay(start), "2027-01-07");
});

test("a date long past goes to next year", () => {
  const start = inferred("2026-10-01", true, christmasDay);
  assert.equal(localDay(start), "2027-10-01");
});

test("a time already passed today is still ambiguous", () => {
  assert.equal(inferred("2026-12-25T08:00:00", false, christmasDay), null);
});
