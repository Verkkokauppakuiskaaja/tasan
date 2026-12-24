import Anthropic from "@anthropic-ai/sdk";

export const STEPS_PROMPT_VERSION = "steps-2";

const MAX_STEPS = 8;
const MAX_TOKENS = 2000;

const STYLES = {
  brief:
    "Brief: 2-5 short imperative steps, a few words each. No explanations, no detail field unless something essential (a size, an address) would otherwise be missing. The message is one short sentence.",
  detailed:
    "Detailed: 3-8 steps. Each title says exactly what to do; the detail field says where, how, and how to know it is done (sizes, places, what to check first). Assume the person has not done this before. The message is two or three plain sentences.",
  relaxed:
    "Relaxed: 3-6 steps in a warm, light, encouraging tone, with the reason behind the task where it helps. Never patronising. The message is friendly, thanks them, and is at most two sentences.",
};

const LANGUAGES = {
  fi: "Finnish",
  en: "English",
  sv: "Swedish",
};

export const STEPS_OUTPUT_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["steps", "message"],
  properties: {
    steps: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: ["title", "detail"],
        properties: {
          title: { type: "string" },
          detail: { type: ["string", "null"] },
        },
      },
    },
    message: { type: "string" },
  },
};

export const STEPS_SYSTEM_PROMPT = `You help a family share household and family logistics fairly. One adult is handing a task over to another adult, and you split the task into concrete steps written for the receiver, so that the receiver can do it without asking anything and nobody has to remind or nag.

Rules:
- Write the steps in the order they are done. Each step is one concrete action the receiver can tick off.
- Use only facts that are in the task or the family context. Never invent names, sizes, shops, prices, dates or addresses. Where a fact is missing, make finding it out a step (for example "Check Liisa's current shoe size").
- Include preparation that is easy to forget: checking sizes, booking ahead, buying a present card, bringing equipment, telling the child.
- The last step finishes the task; do not add "mark as done in the app".
- Follow the receiver's own notes about how they want instructions.
- Write for adults, plainly, without moralising about sharing chores.
- The message is a short note from the person handing the task over to the receiver, in the requested style, in first person. It must not nag or guilt.`;

function clean(value, max) {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

/*
 * Accepts the app's request body and returns a normalized one, or
 * throws with a message for a 400 answer.
 */
export function normalizeStepsRequest(body) {
  const task = body?.task ?? {};
  const recipient = body?.recipient ?? {};
  const title = clean(task.title, 300);
  if (!title) {
    throw new Error("Missing task.title");
  }
  const style = Object.hasOwn(STYLES, recipient.style) ? recipient.style : "brief";
  const language = Object.hasOwn(LANGUAGES, body?.language) ? body.language : "fi";
  return {
    task: {
      title,
      notes: clean(task.notes, 2000),
      area: clean(task.area, 100),
      child: clean(task.child, 200),
      eventDate: clean(task.eventDate, 40),
      prepDate: clean(task.prepDate, 40),
      location: clean(task.location, 200),
    },
    recipient: {
      name: clean(recipient.name, 100),
      style,
      notes: clean(recipient.notes, 500),
    },
    from: clean(body?.from, 100),
    memory: (Array.isArray(body?.memory) ? body.memory : [])
      .map((fact) => clean(fact, 300))
      .filter(Boolean)
      .slice(0, 20),
    language,
    today: clean(body?.today, 40),
  };
}

export function buildStepsPrompt(request) {
  const { task, recipient } = request;
  const lines = [
    `Write everything in ${LANGUAGES[request.language]}.`,
    `Instruction style: ${STYLES[recipient.style]}`,
    "",
    "Task:",
    `- Title: ${task.title}`,
  ];
  if (task.notes) lines.push(`- Notes: ${task.notes}`);
  if (task.area) lines.push(`- Family area: ${task.area}`);
  if (task.child) lines.push(`- About: ${task.child}`);
  if (task.eventDate) lines.push(`- Event date: ${task.eventDate}`);
  if (task.prepDate) lines.push(`- Preparation date: ${task.prepDate}`);
  if (task.location) lines.push(`- Place: ${task.location}`);
  if (request.today) lines.push(`- Today is ${request.today}`);
  lines.push("", "Receiver:", `- Name: ${recipient.name || "the other adult"}`);
  if (recipient.notes) lines.push(`- Their own notes on instructions: ${recipient.notes}`);
  if (request.from) lines.push(`- Handed over by: ${request.from}`);
  if (request.memory?.length) {
    lines.push("", "What the family keeps in memory (use only what matters for this task):");
    for (const fact of request.memory) lines.push(`- ${fact}`);
  }
  return lines.join("\n");
}

export function normalizeStepsResult(payload) {
  const steps = (Array.isArray(payload?.steps) ? payload.steps : [])
    .map((step) => ({
      title: clean(step?.title, 200),
      detail: clean(step?.detail, 500) || null,
    }))
    .filter((step) => step.title)
    .slice(0, MAX_STEPS);
  return {
    steps,
    message: clean(payload?.message, 400),
  };
}

/*
 * One Claude call with structured outputs: the reply is JSON that
 * matches STEPS_OUTPUT_SCHEMA.
 */
export async function splitTaskWithClaude({ request, env }) {
  const apiKey = (env.CLAUDE_API_KEY || "").trim();
  const model = (env.CLAUDE_MODEL || "").trim();
  if (!apiKey) throw new Error("Missing CLAUDE_API_KEY");
  if (!model) throw new Error("Missing CLAUDE_MODEL");

  const client = new Anthropic({ apiKey, maxRetries: 2, timeout: 40 * 1000 });
  const response = await client.messages.create({
    model,
    max_tokens: MAX_TOKENS,
    system: STEPS_SYSTEM_PROMPT,
    output_config: {
      format: { type: "json_schema", schema: STEPS_OUTPUT_SCHEMA },
    },
    messages: [{ role: "user", content: buildStepsPrompt(request) }],
  });

  if (response.stop_reason === "refusal") {
    throw new Error("Claude declined to split this task.");
  }
  if (response.stop_reason === "max_tokens") {
    throw new Error("Claude response was cut off at max_tokens.");
  }
  const text = response.content
    .filter((block) => block.type === "text")
    .map((block) => block.text)
    .join("");

  let payload;
  try {
    payload = JSON.parse(text);
  } catch {
    throw new Error(`Claude returned invalid JSON: ${text.slice(0, 300)}`);
  }
  const result = normalizeStepsResult(payload);
  if (result.steps.length === 0) {
    throw new Error("Claude returned no steps.");
  }
  return result;
}
