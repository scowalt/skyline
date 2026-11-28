ALTER TABLE flights ADD COLUMN last_polled_at INTEGER;
ALTER TABLE flights ADD COLUMN alerted_departure INTEGER;
ALTER TABLE flights ADD COLUMN alerted_arrival INTEGER;
ALTER TABLE flights ADD COLUMN alerted_inbound_projection INTEGER;

CREATE UNIQUE INDEX IF NOT EXISTS idx_flights_ident_date ON flights (ident, flight_date);

CREATE TABLE IF NOT EXISTS airports (
  code TEXT PRIMARY KEY,
  icao TEXT,
  iata TEXT,
  name TEXT,
  city TEXT,
  timezone TEXT,
  latitude REAL,
  longitude REAL,
  fetched_at INTEGER NOT NULL
);
