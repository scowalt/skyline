export interface FlightStatsLegRef {
  year: string;
  month: string;
  day: string;
  flightId: string;
}

export function flightStatsLegRefs(otherDaysBody: string, date: string): FlightStatsLegRef[] {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date);
  if (match === null) return [];
  const targetYear = Number(match[1]);
  const targetMonth = Number(match[2]);
  const targetDay = Number(match[3]);
  const parsed = JSON.parse(otherDaysBody) as { data?: Array<{ flights?: Array<{ url?: string }> }> };
  if (!Array.isArray(parsed.data)) throw new Error("Missing FlightStats dates");
  const refs: FlightStatsLegRef[] = [];
  for (const dayEntry of parsed.data ?? []) {
    for (const flight of dayEntry.flights ?? []) {
      if (typeof flight.url !== "string") continue;
      const params = new URL(flight.url, "https://www.flightstats.com").searchParams;
      const year = params.get("year");
      const month = params.get("month");
      const day = params.get("date");
      const flightId = params.get("flightId");
      if (year === null || month === null || day === null || flightId === null) continue;
      if (Number(year) === targetYear && Number(month) === targetMonth && Number(day) === targetDay) {
        refs.push({ year, month, day, flightId });
      }
    }
  }
  return refs;
}

export function trimFlightStatsLeg(leg: Record<string, unknown>): Record<string, unknown> {
  const positional = leg["positional"];
  if (typeof positional !== "object" || positional === null) return leg;
  const flexTrack = (positional as Record<string, unknown>)["flexTrack"];
  if (typeof flexTrack !== "object" || flexTrack === null) return leg;
  const positions = (flexTrack as Record<string, unknown>)["positions"];
  if (!Array.isArray(positions) || positions.length <= 2) return leg;
  return {
    ...leg,
    positional: {
      ...(positional as Record<string, unknown>),
      flexTrack: {
        ...(flexTrack as Record<string, unknown>),
        positions: [positions[0], positions[positions.length - 1]],
      },
    },
  };
}

interface Fetched {
  status: number;
  body: string;
}

export async function flightStats(
  airline: "DL" | "WN",
  number: string,
  date: string,
  fetcher: (url: string) => Promise<Fetched>,
): Promise<Record<string, unknown>[] | null> {
  const days = await fetcher(`https://www.flightstats.com/v2/api-next/flight-tracker/other-days/${airline}/${number}`);
  if (days.status !== 200) return null;
  const refs = flightStatsLegRefs(days.body, date);
  const legs: Record<string, unknown>[] = [];
  for (const ref of refs) {
    const detail = await fetcher(
      `https://www.flightstats.com/v2/api-next/flight-tracker/${airline}/${number}/${ref.year}/${ref.month}/${ref.day}/${ref.flightId}`,
    );
    if (detail.status !== 200) return null;
    const data = (JSON.parse(detail.body) as { data?: Record<string, unknown> | null }).data;
    if (data == null || typeof data["flightId"] !== "number") return null;
    legs.push(trimFlightStatsLeg(data));
  }
  return legs;
}
