export function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

export function errorResponse(status: number, error: string, message?: string): Response {
  return json(message === undefined ? { error } : { error, message }, status);
}

export function noContent(): Response {
  return new Response(null, { status: 204 });
}
