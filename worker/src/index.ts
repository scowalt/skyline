import type { Context, Env } from "./context";
import { waitingOutExports } from "./d1Export";
import { runCronTick } from "./heartbeat";
import { realSleep } from "./relay";
import { handleRequest } from "./router";

function contextFor(env: Env, nowMillis: number): Context {
  return {
    env: { ...env, DB: waitingOutExports(env.DB, realSleep) },
    fetch: (url, init) => fetch(url, init),
    now: Math.floor(nowMillis / 1000),
    sleep: realSleep,
  };
}

export type { Env };

export default {
  fetch(request, env) {
    return handleRequest(request, contextFor(env, Date.now()));
  },
  scheduled(controller, env, executionContext) {
    executionContext.waitUntil(runCronTick(contextFor(env, controller.scheduledTime), controller.cron));
  },
} satisfies ExportedHandler<Env>;
