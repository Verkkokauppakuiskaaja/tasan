import {
  PROMPT_VERSION,
} from "./lib/prompt.js";

import {
  normalizeDeviceContext,
} from "./lib/deviceContext.js";

import {
  extractEventWithClaude,
} from "./lib/anthropic.js";

import {
  STEPS_PROMPT_VERSION,
  normalizeStepsRequest,
  splitTaskWithClaude,
} from "./lib/taskSteps.js";

import {
  HOMEWORK_PROMPT_VERSION,
  MAX_HOMEWORK_ITEMS,
  extractHomeworkWithClaude,
} from "./lib/homework.js";

import {
  HOMEWORK_HELP_PROMPT_VERSION,
  HelpRequestError,
  homeworkHelpWithClaude,
  normalizeHelpRequest,
} from "./lib/homeworkHelp.js";

import {
  ITEMS_PROMPT_VERSION,
  extractItemsWithClaude,
  normalizeItemsRequest,
} from "./lib/items.js";

import {
  PREP_PROMPT_VERSION,
  PrepRequestError,
  normalizePrepRequest,
  suggestPrepWithClaude,
} from "./lib/prepSuggestions.js";

import {
  TIMETABLE_PROMPT_VERSION,
  extractTimetableWithClaude,
} from "./lib/timetable.js";

const WORKER_VERSION =
  "1.5";

const MAX_EVENTS =
  10;

const MAX_BODY_BYTES =
  64 * 1024;

const MAX_OCR_CHARS =
  10000;

/*
 * The app sends a shared key in X-Tasan-Key. It is not a
 * secret in the strict sense (it ships inside the app), but it
 * keeps casual scanners and bots from spending Claude credits.
 * Fails closed: without APP_KEY configured, nothing is accepted.
 */
function isAuthorized(
  request,
  env
) {
  const expected =
    (env.APP_KEY || "")
      .trim();

  const provided =
    (
      request.headers.get(
        "x-tasan-key"
      ) || ""
    ).trim();

  if (
    !expected
    || expected.length
      !== provided.length
  ) {
    return false;
  }

  let diff = 0;

  for (
    let i = 0;
    i < expected.length;
    i++
  ) {
    diff |=
      expected.charCodeAt(i)
      ^ provided.charCodeAt(i);
  }

  return diff === 0;
}

export default {
  async fetch(request, env) {
    const url =
      new URL(request.url);

    // MARK: - Health

    if (
      url.pathname === "/health"
    ) {
      return Response.json({
        ok: true,

        worker:
          "tasan-ai",

        workerVersion:
          WORKER_VERSION,

        promptVersion:
          PROMPT_VERSION,

        supportsMultipleEvents:
          true,

        maximumEventCandidates:
          MAX_EVENTS,

        supportsTaskSteps:
          true,

        homeworkPromptVersion:
          HOMEWORK_PROMPT_VERSION,

        maximumHomeworkItems:
          MAX_HOMEWORK_ITEMS,

        homeworkHelpPromptVersion:
          HOMEWORK_HELP_PROMPT_VERSION,

        itemsPromptVersion:
          ITEMS_PROMPT_VERSION,

        timetablePromptVersion:
          TIMETABLE_PROMPT_VERSION,

        prepPromptVersion:
          PREP_PROMPT_VERSION,

        supportsMemoryFacts:
          true,
      });
    }

    if (
      url.pathname === "/split-task"
    ) {
      return handleSplitTask(
        request,
        env
      );
    }

    if (
      url.pathname === "/suggest-prep"
    ) {
      return handleSuggestPrep(
        request,
        env
      );
    }

    if (
      url.pathname === "/extract-items"
      || url.pathname === "/extract-timetable"
    ) {
      return handleTextReader(
        request,
        env,
        url.pathname
      );
    }

    // MARK: - Route

    const isHomework =
      url.pathname
        === "/extract-homework";

    const isHomeworkHelp =
      url.pathname
        === "/homework-help";

    if (
      url.pathname
        !== "/extract-event"
      && !isHomework
      && !isHomeworkHelp
    ) {
      return new Response(
        "Not Found",
        {
          status: 404,
        }
      );
    }

    if (
      request.method
        !== "POST"
    ) {
      return new Response(
        "Method Not Allowed",
        {
          status: 405,
        }
      );
    }

    // MARK: - Authorization

    if (
      !isAuthorized(
        request,
        env
      )
    ) {
      return Response.json(
        {
          error:
            "Unauthorized",
        },
        {
          status: 401,
        }
      );
    }

    // MARK: - Request body

    const declaredLength =
      Number(
        request.headers.get(
          "content-length"
        ) || 0
      );

    if (
      declaredLength
        > MAX_BODY_BYTES
    ) {
      return Response.json(
        {
          error:
            "Request too large",
        },
        {
          status: 413,
        }
      );
    }

    const rawBody =
      await request.text();

    if (
      rawBody.length
        > MAX_BODY_BYTES
    ) {
      return Response.json(
        {
          error:
            "Request too large",
        },
        {
          status: 413,
        }
      );
    }

    let body;

    try {
      body =
        JSON.parse(
          rawBody
        );

    } catch {
      return Response.json(
        {
          error:
            "Invalid JSON body",
        },
        {
          status: 400,
        }
      );
    }

    const ocrText =
      typeof body?.ocrText
        === "string"
        ? body.ocrText.trim()
        : "";

    let deviceContext;

    try {
      deviceContext =
        normalizeDeviceContext(
          body?.deviceContext
        );

    } catch (error) {
      return Response.json(
        {
          error:
            error?.message
            ?? "Invalid deviceContext",
        },
        {
          status: 400,
        }
      );
    }

    // MARK: - Homework help

    if (isHomeworkHelp) {
      let helpRequest;

      try {
        helpRequest =
          normalizeHelpRequest(
            body
          );

      } catch (error) {
        if (!(error instanceof HelpRequestError)) {
          throw error;
        }

        return Response.json(
          {
            error:
              error.message,
          },
          {
            status: 400,
          }
        );
      }

      try {
        const help =
          await homeworkHelpWithClaude({
            request:
              helpRequest,

            appLanguage:
              deviceContext.appLanguage,

            env,
          });

        return Response.json({
          ok: true,

          workerVersion:
            WORKER_VERSION,

          promptVersion:
            HOMEWORK_HELP_PROMPT_VERSION,

          help,
        });

      } catch (error) {
        return Response.json(
          {
            ok: false,

            workerVersion:
              WORKER_VERSION,

            promptVersion:
              HOMEWORK_HELP_PROMPT_VERSION,

            error:
              error?.message
              ?? "Unknown error",
          },
          {
            status: 500,
          }
        );
      }
    }

    if (!ocrText) {
      return Response.json(
        {
          error:
            "Missing ocrText",
        },
        {
          status: 400,
        }
      );
    }

    if (
      ocrText.length
        > MAX_OCR_CHARS
    ) {
      return Response.json(
        {
          error:
            "ocrText too long",
        },
        {
          status: 413,
        }
      );
    }

    // MARK: - Homework

    if (isHomework) {
      try {
        // An empty list is a valid answer: the text had nothing to do.
        const items =
          await extractHomeworkWithClaude({
            ocrText,
            deviceContext,
            env,
          });

        return Response.json({
          ok: true,

          workerVersion:
            WORKER_VERSION,

          promptVersion:
            HOMEWORK_PROMPT_VERSION,

          items,
        });

      } catch (error) {
        return Response.json(
          {
            ok: false,

            workerVersion:
              WORKER_VERSION,

            promptVersion:
              HOMEWORK_PROMPT_VERSION,

            error:
              error?.message
              ?? "Unknown error",
          },
          {
            status: 500,
          }
        );
      }
    }

    // MARK: - Extraction

    try {
      const result =
        await extractEventWithClaude({
          ocrText,
          deviceContext,
          env,
        });

      const events =
        normalizeEventsResult(
          result
        );

      if (
        events.length === 0
      ) {
        throw new Error(
          "No usable event candidates returned"
        );
      }

      /*
       * Backwards compatibility:
       *
       * Existing iOS versions still read:
       *
       *   response.event
       *
       * New versions will read:
       *
       *   response.events
       *
       * Keep both temporarily.
       */
      return Response.json({
        ok: true,

        workerVersion:
          WORKER_VERSION,

        promptVersion:
          PROMPT_VERSION,

        model:
          env.CLAUDE_MODEL
          ?? null,

        event:
          events[0],

        events,
      });

    } catch (error) {
      return Response.json(
        {
          ok: false,

          workerVersion:
            WORKER_VERSION,

          promptVersion:
            PROMPT_VERSION,

          error:
            error?.message
            ?? "Unknown error",
        },
        {
          status: 500,
        }
      );
    }
  },
};

// MARK: - Result normalization

function normalizeEventsResult(
  result
) {
  /*
   * New expected mapper result:
   *
   * {
   *   events: [...]
   * }
   */
  if (
    Array.isArray(
      result?.events
    )
  ) {
    return result.events
      .slice(
        0,
        MAX_EVENTS
      );
  }

  /*
   * Transitional structure in case
   * anthropic.js wraps mapper output:
   *
   * {
   *   event: {
   *     events: [...]
   *   }
   * }
   */
  if (
    Array.isArray(
      result?.event?.events
    )
  ) {
    return result.event.events
      .slice(
        0,
        MAX_EVENTS
      );
  }

  /*
   * Old single-event structure.
   *
   * This keeps the Worker compatible
   * while the backend files are being
   * migrated one at a time.
   */
  if (
    result
    && typeof result === "object"
    && !Array.isArray(result)
  ) {
    return [
      result,
    ];
  }

  return [];
}

// MARK: - Task steps

/*
 * "Pilko askeliin": the app sends a task and how the receiver
 * likes instructions, and gets back steps and a short message in
 * that style. Same key, limits and error shape as /extract-event.
 */
async function handleSplitTask(request, env) {
  if (request.method !== "POST") {
    return new Response("Method Not Allowed", { status: 405 });
  }
  if (!isAuthorized(request, env)) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  const rawBody = await request.text();
  if (rawBody.length > MAX_BODY_BYTES) {
    return Response.json({ error: "Request too large" }, { status: 413 });
  }

  let stepsRequest;
  try {
    stepsRequest = normalizeStepsRequest(JSON.parse(rawBody));
  } catch (error) {
    return Response.json(
      { error: error instanceof SyntaxError ? "Invalid JSON body" : error.message },
      { status: 400 }
    );
  }

  try {
    const result = await splitTaskWithClaude({ request: stepsRequest, env });
    return Response.json({
      ok: true,
      workerVersion: WORKER_VERSION,
      promptVersion: STEPS_PROMPT_VERSION,
      ...result,
    });
  } catch (error) {
    return Response.json(
      {
        ok: false,
        workerVersion: WORKER_VERSION,
        promptVersion: STEPS_PROMPT_VERSION,
        error: error?.message ?? "Unknown error",
      },
      { status: 500 }
    );
  }
}

// MARK: - Preparation suggestions

/*
 * "Ennakoiva Tasan!": coming events and the family's memory in,
 * a few preparation tasks out. An empty list is a valid answer.
 */
async function handleSuggestPrep(request, env) {
  if (request.method !== "POST") {
    return new Response("Method Not Allowed", { status: 405 });
  }
  if (!isAuthorized(request, env)) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  const rawBody = await request.text();
  if (rawBody.length > MAX_BODY_BYTES) {
    return Response.json({ error: "Request too large" }, { status: 413 });
  }

  let prepRequest;
  try {
    prepRequest = normalizePrepRequest(JSON.parse(rawBody));
  } catch (error) {
    const known = error instanceof SyntaxError || error instanceof PrepRequestError;
    return Response.json(
      { error: error instanceof SyntaxError ? "Invalid JSON body" : known ? error.message : "Invalid request" },
      { status: 400 }
    );
  }

  try {
    const result = await suggestPrepWithClaude({ request: prepRequest, env });
    return Response.json({
      ok: true,
      workerVersion: WORKER_VERSION,
      promptVersion: PREP_PROMPT_VERSION,
      ...result,
    });
  } catch (error) {
    return Response.json(
      {
        ok: false,
        workerVersion: WORKER_VERSION,
        promptVersion: PREP_PROMPT_VERSION,
        error: error?.message ?? "Unknown error",
      },
      { status: 500 }
    );
  }
}

// MARK: - Notes and timetables

/*
 * "Sano se" / "Kuvasta tehtävä" (/extract-items) and "Lukujärjestys
 * kuvasta" (/extract-timetable). Same key, limits and error shape
 * as /extract-event. An empty result is a valid answer.
 */
async function handleTextReader(request, env, pathname) {
  if (request.method !== "POST") {
    return new Response("Method Not Allowed", { status: 405 });
  }
  if (!isAuthorized(request, env)) {
    return Response.json({ error: "Unauthorized" }, { status: 401 });
  }
  const declaredLength = Number(request.headers.get("content-length") || 0);
  const rawBody = declaredLength > MAX_BODY_BYTES ? null : await request.text();
  if (rawBody === null || rawBody.length > MAX_BODY_BYTES) {
    return Response.json({ error: "Request too large" }, { status: 413 });
  }

  let body;
  let deviceContext;
  let options;
  try {
    body = JSON.parse(rawBody);
    deviceContext = normalizeDeviceContext(body?.deviceContext);
    options = pathname === "/extract-items" ? normalizeItemsRequest(body) : {};
  } catch (error) {
    return Response.json(
      { error: error instanceof SyntaxError ? "Invalid JSON body" : error?.message ?? "Invalid request" },
      { status: 400 }
    );
  }

  const ocrText = typeof body?.ocrText === "string" ? body.ocrText.trim() : "";
  if (!ocrText) {
    return Response.json({ error: "Missing ocrText" }, { status: 400 });
  }
  if (ocrText.length > MAX_OCR_CHARS) {
    return Response.json({ error: "ocrText too long" }, { status: 413 });
  }

  const promptVersion = pathname === "/extract-items" ? ITEMS_PROMPT_VERSION : TIMETABLE_PROMPT_VERSION;
  try {
    const result =
      pathname === "/extract-items"
        ? await extractItemsWithClaude({ text: ocrText, ...options, deviceContext, env })
        : { lessons: await extractTimetableWithClaude({ ocrText, env }) };
    return Response.json({ ok: true, workerVersion: WORKER_VERSION, promptVersion, ...result });
  } catch (error) {
    return Response.json(
      { ok: false, workerVersion: WORKER_VERSION, promptVersion, error: error?.message ?? "Unknown error" },
      { status: 500 }
    );
  }
}
