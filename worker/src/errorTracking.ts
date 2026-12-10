import type { Context } from "./context";

export const ERROR_TRACKING_LIB = "skyline-worker";
const SEND_TIMEOUT_MS = 5_000;
const MAX_FRAMES = 50;

export type ErrorOrigin =
  | { kind: "fetch"; method: string; url: string }
  | { kind: "scheduled"; cron: string };

interface StackFrame {
  platform: "node:javascript";
  function: string;
  filename: string;
  lineno?: number;
  colno?: number;
  in_app: boolean;
}

const REDACTIONS: ReadonlyArray<[RegExp, string]> = [
  [/(https?:\/\/)[^/@\s]+@/gi, "$1[REDACTED]@"],
  [/(https?:\/\/[^\s'"<>?#]+)[?#][^\s'"<>)]*/gi, "$1"],
  [/\b(Bearer|Basic)\s+[^\s,;"')]+/gi, "$1 [REDACTED]"],
  [/\b(authorization|api[_-]?key|token|secret|password|cookie)\s*([:=])\s*[^\s,;&"')]+/gi, "$1$2[REDACTED]"],
  [/\b[0-9a-f]{32,}\b/gi, "[REDACTED]"],
  [/-----BEGIN [A-Z ]+-----[\s\S]*?-----END [A-Z ]+-----/g, "[REDACTED]"],
  [/\bph[cxs]_[A-Za-z0-9_-]{8,}\b/g, "[REDACTED]"],
];

function secretValues(context: Context): string[] {
  const { env } = context;
  return [env.SKYLINE_API_TOKEN, env.APNS_PRIVATE_KEY, env.ERROR_TRACKING_KEY, env.ALERTS_HEARTBEAT_TOKEN].filter(
    (value): value is string => typeof value === "string" && value.length >= 8,
  );
}

export function scrub(text: string, secrets: readonly string[] = []): string {
  const withoutSecrets = secrets.reduce((current, secret) => current.split(secret).join("[REDACTED]"), text);
  return REDACTIONS.reduce((current, [pattern, replacement]) => current.replace(pattern, replacement), withoutSecrets);
}

function endpoint(host: string | undefined): string | null {
  if (host === undefined) return null;
  try {
    const url = new URL(host.trim());
    if (url.protocol !== "https:" && url.protocol !== "http:") return null;
    return new URL("/i/v0/e/", url.origin).href;
  } catch {
    return null;
  }
}

function parseFrame(line: string, clean: (text: string) => string): StackFrame | null {
  const match = /^\s*at (?:(.+?) \()?(.+?):(\d+):(\d+)\)?\s*$/.exec(line);
  if (match === null) return null;
  const [, fn, file, lineNumber, column] = match;
  const filename = clean((file ?? "").replace(/[?#].*$/, ""));
  return {
    platform: "node:javascript",
    function: clean(fn ?? "<anonymous>"),
    filename,
    lineno: Number(lineNumber),
    colno: Number(column),
    in_app: !/^(node:|cloudflare:|internal\/)|node_modules\//.test(filename),
  };
}

function frames(stack: string | undefined, clean: (text: string) => string): StackFrame[] {
  if (stack === undefined) return [];
  return stack
    .split("\n")
    .map((line) => parseFrame(line, clean))
    .filter((frame): frame is StackFrame => frame !== null)
    .slice(0, MAX_FRAMES)
    .reverse();
}

function originProperties(origin: ErrorOrigin, clean: (text: string) => string): Record<string, string> {
  if (origin.kind === "scheduled") return { handler: "scheduled", transaction: `cron ${origin.cron}` };
  const url = new URL(origin.url);
  return {
    handler: "fetch",
    transaction: `${origin.method} ${clean(url.pathname)}`,
    request_method: origin.method,
    request_url: clean(`${url.origin}${url.pathname}`),
  };
}

export function exceptionEvent(context: Context, key: string, origin: ErrorOrigin, error: unknown): Record<string, unknown> {
  const secrets = [key, ...secretValues(context)];
  const clean = (text: string) => scrub(text, secrets);
  const failure = error instanceof Error ? error : new Error(String(error));
  const stackFrames = frames(failure.stack, clean);
  return {
    api_key: key,
    event: "$exception",
    distinct_id: ERROR_TRACKING_LIB,
    timestamp: new Date(context.now * 1000).toISOString(),
    properties: {
      $exception_list: [
        {
          type: clean(failure.name),
          value: clean(failure.message),
          mechanism: { type: origin.kind, handled: false, synthetic: false },
          ...(stackFrames.length === 0 ? {} : { stacktrace: { type: "raw", frames: stackFrames } }),
        },
      ],
      $exception_level: "error",
      $process_person_profile: false,
      $lib: ERROR_TRACKING_LIB,
      ...originProperties(origin, clean),
    },
  };
}

export async function reportError(context: Context, origin: ErrorOrigin, error: unknown): Promise<void> {
  try {
    const target = endpoint(context.env.ERROR_TRACKING_HOST);
    const key = context.env.ERROR_TRACKING_KEY?.trim();
    if (target === null || key === undefined || key === "") return;
    const response = await context.fetch(target, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify(exceptionEvent(context, key, origin, error)),
      signal: AbortSignal.timeout(SEND_TIMEOUT_MS),
    });
    if (!response.ok) console.error(`Error tracking refused the report with ${response.status}`);
  } catch (failure) {
    console.error("Error tracking is unreachable", failure instanceof Error ? failure.name : "unknown");
  }
}
