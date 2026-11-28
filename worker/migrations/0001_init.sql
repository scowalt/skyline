CREATE TABLE IF NOT EXISTS flights (
  id TEXT PRIMARY KEY,
  fa_flight_id TEXT UNIQUE,
  ident TEXT NOT NULL,
  flight_date TEXT NOT NULL,
  source TEXT NOT NULL,
  confirmation_code TEXT,
  seat TEXT,
  notes TEXT,
  status_json TEXT,
  inbound_json TEXT,
  next_poll_at INTEGER NOT NULL DEFAULT 0,
  archived INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_flights_poll ON flights (archived, next_poll_at);

CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  apns_token TEXT NOT NULL,
  live_activity_start_token TEXT,
  environment TEXT NOT NULL DEFAULT 'production',
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS live_activity_tokens (
  flight_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  push_token TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (flight_id, device_id),
  FOREIGN KEY (flight_id) REFERENCES flights(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS sent_alerts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  flight_id TEXT NOT NULL,
  alert_key TEXT NOT NULL,
  sent_at INTEGER NOT NULL,
  UNIQUE (flight_id, alert_key),
  FOREIGN KEY (flight_id) REFERENCES flights(id) ON DELETE CASCADE
);
