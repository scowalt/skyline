# Skyline's lounge list matches the Amex Platinum lounge pages for every airport it covers

## Proof

`proof` fetches the Amex Platinum lounge page for each airport in `Core/lounges.json`
(`americanexpress.com/en-us/travel/lounges/the-platinum-card/<IATA>/`) and compares every
lounge card (name and location) with `amex-pages.txt`, the snapshot taken the last time someone
reconciled `Core/lounges.json` against those pages. A `+` line is a lounge Amex added or renamed,
and a `-` line is one Amex dropped. Passing means nothing changed since the last reconciliation.
It fails loudly when a page can't be fetched or its layout changes.

## Allowed

- Edit `Core/lounges.json` to match the pages, following the rules in
  `BRIEF.md` in this directory (lounges only, no sleep pods,
  spas or paid-entry lounges; `amexRequiresAirline: "DL"` for Delta Sky Clubs; `terminal: null`
  when the feed's terminal name is unknown). Check Priority Pass flags on prioritypass.com for
  any lounge you add.
- Run `scripts/generate-lounges` and `.agents/outcomes/lounges-match-amex/proof --write` to
  refresh `LoungeData.swift` and `amex-pages.txt`.
- Open a PR and merge it once CI passes. Merging ships a TestFlight build.

## Ask first

- Changing `proof` or this file, other than updating the `CARD` pattern when the Amex page layout changes.
- Adding or dropping airports, or changing app code.
