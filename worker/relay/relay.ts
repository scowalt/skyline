const WORKER_URL = process.env.SKYLINE_WORKER_URL ?? "https://skyline-worker.scowalt.workers.dev";
const API_TOKEN = process.env.SKYLINE_API_TOKEN ?? "";
const LONG_POLL_SECONDS = 20;
const ERROR_BACKOFF_MS = 15_000;
const UNITED_TOKEN_TTL_MS = 50 * 60 * 1000;

const BROWSER_HEADERS = {
  "user-agent":
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
  "accept-language": "en-US,en;q=0.9",
  "accept-encoding": "gzip, deflate, br",
  accept: "application/json",
};

interface RelayRequest {
  key: string;
  airline: string;
  flight_number: string;
  date: string;
}

interface RelayResult {
  key: string;
  status: number;
  body: string;
}

const AIRLINE_TIMEOUT_SECONDS = 20;
const STATUS_MARKER = "\n__skyline_status__";

interface Fetched {
  status: number;
  body: string;
}

async function curl(url: string, options: { headers?: Record<string, string>; body?: string } = {}): Promise<Fetched> {
  const headers = Object.entries({ ...BROWSER_HEADERS, ...options.headers }).flatMap(([name, value]) => ["-H", `${name}: ${value}`]);
  const body = options.body === undefined ? [] : ["--data-binary", options.body];
  const process = Bun.spawn(
    ["curl", "-sS", "--compressed", "-m", String(AIRLINE_TIMEOUT_SECONDS), "-w", `${STATUS_MARKER}%{http_code}`, ...headers, ...body, url],
    { stdout: "pipe", stderr: "pipe" },
  );
  const [output, errors, exitCode] = await Promise.all([new Response(process.stdout).text(), new Response(process.stderr).text(), process.exited]);
  if (exitCode !== 0) throw new Error(`curl ${url} exited ${exitCode}: ${errors.trim()}`);
  const split = output.lastIndexOf(STATUS_MARKER);
  return { status: Number(output.slice(split + STATUS_MARKER.length)), body: output.slice(0, split) };
}

let unitedToken: { value: string; expires: number } | null = null;

async function unitedAuth(): Promise<string> {
  if (unitedToken !== null && Date.now() < unitedToken.expires) return unitedToken.value;
  const response = await curl("https://www.united.com/api/auth/anonymous-token");
  const value = (JSON.parse(response.body) as { data?: { token?: { hash?: string } } }).data?.token?.hash;
  if (response.status !== 200 || value === undefined) throw new Error(`United token request returned ${response.status}`);
  unitedToken = { value, expires: Date.now() + UNITED_TOKEN_TTL_MS };
  return value;
}

async function united(request: RelayRequest): Promise<Fetched> {
  const url = `https://www.united.com/api/flightstatus/status/${request.flight_number}/${request.date}?carrierCode=UA`;
  const response = await curl(url, { headers: { "x-authorization-api": `bearer ${await unitedAuth()}` } });
  if (response.status === 401 || response.status === 403) unitedToken = null;
  return response;
}

function american(request: RelayRequest): Promise<Fetched> {
  return curl("https://www.aa.com/flightinfo/v1.2/", {
    headers: { "content-type": "application/json", "client-details": "aa-ct-aacom/flifoui" },
    body: JSON.stringify([
      { airlineCode: "AA", flightNumber: request.flight_number, fltOrgDate: request.date, orgAirportCode: "", destAirportCode: "" },
    ]),
  });
}

const FETCHERS: Record<string, (request: RelayRequest) => Promise<Fetched>> = { UA: united, AA: american };

async function fetchOne(request: RelayRequest): Promise<RelayResult> {
  const fetcher = FETCHERS[request.airline];
  if (fetcher === undefined) return { key: request.key, status: 404, body: "" };
  try {
    const response = await fetcher(request);
    console.log(`${request.key} -> ${response.status}`);
    return { key: request.key, status: response.status === 400 ? 404 : response.status, body: response.body };
  } catch (error) {
    console.error(`${request.key} failed`, error);
    return { key: request.key, status: 0, body: "" };
  }
}

async function worker(path: string, init: RequestInit = {}): Promise<Response> {
  const response = await fetch(`${WORKER_URL}${path}`, {
    signal: AbortSignal.timeout((LONG_POLL_SECONDS + 15) * 1000),
    ...init,
    headers: { authorization: `Bearer ${API_TOKEN}`, "content-type": "application/json", ...init.headers },
  });
  if (!response.ok) throw new Error(`Worker ${path} returned ${response.status}`);
  return response;
}

async function cycle(): Promise<void> {
  const { requests } = (await (await worker(`/v1/relay/requests?wait=${LONG_POLL_SECONDS}`)).json()) as {
    requests: RelayRequest[];
  };
  if (requests.length === 0) return;
  const results = await Promise.all(requests.map(fetchOne));
  await worker("/v1/relay/results", { method: "POST", body: JSON.stringify({ results }) });
}

if (API_TOKEN === "") throw new Error("SKYLINE_API_TOKEN is required");
console.log(`Skyline relay polling ${WORKER_URL}`);
for (;;) {
  try {
    await cycle();
  } catch (error) {
    console.error("Relay cycle failed", error);
    await Bun.sleep(ERROR_BACKOFF_MS);
  }
}
