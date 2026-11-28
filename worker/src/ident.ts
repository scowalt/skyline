export interface FlightIdent {
  airline: string;
  number: string;
  normalized: string;
}

const IDENT_PATTERN = /^([A-Z]{3}|[A-Z0-9]{2})\s*(\d{1,4})$/;

export function parseIdent(raw: string): FlightIdent | null {
  const match = IDENT_PATTERN.exec(raw.trim().toUpperCase());
  if (!match) return null;
  const [, airline, digits] = match;
  if (airline === undefined || digits === undefined || /^\d{2}$/.test(airline)) return null;
  const number = String(Number(digits));
  if (number === "0") return null;
  return { airline, number, normalized: `${airline}${number}` };
}
