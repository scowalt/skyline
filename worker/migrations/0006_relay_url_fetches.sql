CREATE TABLE IF NOT EXISTS url_fetches (
  url TEXT PRIMARY KEY,
  requested_at INTEGER NOT NULL,
  fetched_at INTEGER,
  http_status INTEGER,
  body TEXT
);

CREATE INDEX IF NOT EXISTS idx_url_fetches_pending ON url_fetches (requested_at, fetched_at);
