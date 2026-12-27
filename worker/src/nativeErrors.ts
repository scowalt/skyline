import { sendException } from "../relay/reporting";
import type { Context } from "./context";
import { errorResponse, noContent } from "./http";
import { asObject } from "./json";

const messages = {
  outbox_read: "Skyline could not read pending edits.",
  outbox_decode: "Skyline could not decode pending edits.",
  outbox_write: "Skyline could not save pending edits.",
  snapshot_decode: "Skyline could not decode a flight snapshot.",
  response_decode: "Skyline could not decode a successful response.",
  push_registration: "Skyline could not register for push notifications.",
  device_registration: "Skyline could not register the device with the Worker.",
  activity_start: "Skyline could not start a Live Activity.",
  activity_registration: "Skyline could not register a Live Activity with the Worker.",
};

type Code = keyof typeof messages;
interface NativeError {
  code: Code;
  platform: "ios";
  build: string;
}

const nextReport = new Map<Code, number>();

function isCode(code: unknown): code is Code {
  return typeof code === "string" && Object.hasOwn(messages, code);
}

async function readReport(request: Request): Promise<NativeError | null> {
  if (!request.body || request.headers.get("content-type")?.split(";")[0]?.trim().toLowerCase() !== "application/json") return null;
  try {
    const bytes = new Uint8Array(256);
    let size = 0;
    for await (const chunk of request.body) {
      if (size + chunk.byteLength > bytes.length) return null;
      bytes.set(chunk, size);
      size += chunk.byteLength;
    }
    const body = asObject(JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes.subarray(0, size))));
    if (!body || Object.keys(body).length !== 3) return null;
    const { code, platform, build } = body;
    if (!isCode(code) || platform !== "ios" || typeof build !== "string" || !/^\d{1,12}(?:\.\d{1,10}){0,2}$/.test(build)) return null;
    return { code, platform, build };
  } catch {
    return null;
  }
}

export async function nativeError(context: Context, request: Request): Promise<Response> {
  const report = await readReport(request);
  if (!report) return errorResponse(400, "invalid_request");
  const { code, platform, build } = report;
  if (context.now < (nextReport.get(code) ?? 0)) return noContent();
  const work = sendException(context, () => {
    nextReport.set(code, context.now + 15 * 60);
    return {
      handler: "native",
      platform,
      build,
      $geoip_disable: true,
      $exception_list: [{
        type: `SkylineNative_${code}`,
        value: messages[code],
        mechanism: { type: "native", handled: true, synthetic: true },
      }],
    };
  }, "skyline-native");
  if (context.waitUntil) context.waitUntil(work);
  else await work;
  return noContent();
}
