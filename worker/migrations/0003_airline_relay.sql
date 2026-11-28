DROP TABLE IF EXISTS airports;

CREATE TABLE IF NOT EXISTS airline_fetches (
  query_key TEXT PRIMARY KEY,
  airline TEXT NOT NULL,
  flight_number TEXT NOT NULL,
  flight_date TEXT NOT NULL,
  requested_at INTEGER NOT NULL,
  fetched_at INTEGER,
  http_status INTEGER,
  body TEXT
);

CREATE INDEX IF NOT EXISTS idx_airline_fetches_pending ON airline_fetches (requested_at, fetched_at);

CREATE TABLE IF NOT EXISTS relay_heartbeat (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  last_seen INTEGER NOT NULL
);
