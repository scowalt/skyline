import type { FetchFn } from "../../src/context";

export interface RecordedRequest {
  url: URL;
  method: string;
  headers: Headers;
  body: string | null;
}

type Responder = (request: RecordedRequest) => Response | Promise<Response>;

interface Route {
  method: string;
  pattern: RegExp;
  respond: Responder;
}

export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}

export class FakeNetwork {
  readonly requests: RecordedRequest[] = [];
  private routes: Route[] = [];

  on(method: string, pattern: RegExp, respond: Responder): this {
    this.routes = [{ method, pattern, respond }, ...this.routes];
    return this;
  }

  onJson(method: string, pattern: RegExp, body: unknown, status = 200): this {
    return this.on(method, pattern, () => jsonResponse(body, status));
  }

  readonly fetch: FetchFn = async (url, init) => {
    const recorded: RecordedRequest = {
      url: new URL(url),
      method: init.method ?? "GET",
      headers: new Headers(init.headers),
      body: typeof init.body === "string" ? init.body : null,
    };
    this.requests.push(recorded);
    const route = this.routes.find(
      (candidate) => candidate.method === recorded.method && candidate.pattern.test(recorded.url.href),
    );
    if (route === undefined) throw new Error(`Unexpected ${recorded.method} ${recorded.url.href}`);
    return route.respond(recorded);
  };

  sent(host: string): RecordedRequest[] {
    return this.requests.filter((request) => request.url.host === host);
  }

  clear(): void {
    this.requests.length = 0;
  }
}
