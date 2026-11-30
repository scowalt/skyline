# Lounge research brief

Goal: an accurate, current (late 2026) list of airside lounges at given US airports that an
**American Express Platinum** cardholder can enter (Amex Global Lounge Collection: Centurion
Lounge/Studio, Escape Lounges – The Centurion Studio Partner, Delta Sky Club (only when flying Delta),
Plaza Premium, Airspace, Lufthansa, etc.) and/or a **Priority Pass** member can enter.
Lounges only: skip Priority Pass restaurants, spas, sleep pods, gaming rooms.

Sources, in this order: americanexpress.com/en-us/travel/lounges (Global Lounge Collection pages
per airport), prioritypass.com/airports/... pages, the airport's official site.
Sites often block bots: use `stealthfox get --profile <site> <url>` (see AGENTS.md "Sites that block
automation"). Do not invent lounges; if you can't confirm one, leave it out and say so in notes.

Terminal values MUST match how the airline status feeds name terminals: the worker normalizes a
terminal string by taking the text before the first comma, removing a leading "Terminal ", and
uppercasing ("Terminal 4" -> "4", "Terminal B" -> "B", "S" stays "S"). Use the airport's official
terminal name in that form. When the airport has one terminal, or airside is connected so a
departing passenger can walk to every lounge after one security checkpoint, set "terminal": null.
When terminals are separate airside, set the terminal the lounge is in.

Each lounge in `Core/lounges.json` has this shape:
{
  "airport": "JFK",                 // IATA
  "name": "The Centurion Lounge",
  "terminal": "4",                  // normalized as above, or null
  "location": "Near gate B32, after security",   // short, as the source words it
  "networks": ["amex"],             // any of "amex", "priorityPass"
  "amexRequiresAirline": null,      // "DL" for Delta Sky Club, else null
  "internationalOnly": false,       // true when Amex or Priority Pass admits only international departures
  "source": "https://..."           // URL you confirmed it on
}
