import { sendException } from "../relay/reporting";
import type { Context } from "./context";

export { reportIncident } from "../relay/reporting";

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

export function reportError(context: Context, origin: ErrorOrigin, error: unknown): Promise<void> {
  return sendException(context, (key) => {
    const secrets = [key, ...secretValues(context)];
    const clean = (text: string) => scrub(text, secrets);
    const failure = error instanceof Error ? error : new Error(String(error));
    const stackFrames = frames(failure.stack, clean);
    return {
      $exception_list: [
        {
          type: clean(failure.name),
          value: clean(failure.message),
          mechanism: { type: origin.kind, handled: false, synthetic: false },
          ...(stackFrames.length === 0 ? {} : { stacktrace: { type: "raw", frames: stackFrames } }),
        },
      ],
      ...originProperties(origin, clean),
    };
  });
}
