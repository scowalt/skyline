import json

number, date, origin, destination = args
url = (
    f"https://www.united.com/en/us/fsr/choose-flights?f={origin}&t={destination}&d={date}"
    "&tt=1&sc=7&px=1&taxng=1&newHP=True&clm=7&st=bestmatches"
)


def events(text):
    for line in text.split("\n"):
        if line.startswith("data: "):
            try:
                yield json.loads(line[6:])
            except ValueError:
                pass


def matching(text):
    aircraft = {}
    found = None
    for event in events(text):
        if event.get("type") == "equipments":
            for item in event.get("equipments") or []:
                aircraft[item.get("equipmentType")] = item.get("equipmentDescription")
        flight = event.get("flight") if event.get("type") == "flightOption" else None
        if (
            found is None
            and flight
            and flight.get("flightNumber") == number
            and flight.get("marketingCarrier") == "UA"
            and not flight.get("connections")
            and flight.get("origin") == origin
            and flight.get("destination") == destination
        ):
            found = flight
    if found is None:
        return None
    equipment = (found.get("equipmentDisclosures") or {}).get("equipmentType")
    keep = ["departDateTime", "destinationDateTime", "origin", "destination", "originTerminal",
            "destinationTerminal", "orgTimezoneOffset", "destTimezoneOffset", "flightNumber", "operatingCarrier"]
    return {"flight": {name: found.get(name) for name in keep}, "aircraft": aircraft.get(equipment, equipment)}


try:
    with page.expect_response(lambda response: "FetchSSENestedFlights" in response.url, timeout=60000) as captured:
        page.goto(url, wait_until="domcontentloaded")
    response = captured.value
    if response.status != 200:
        print(json.dumps({"status": response.status, "body": ""}))
    else:
        result = matching(response.text())
        print(json.dumps({"status": 404, "body": ""} if result is None else {"status": 200, "body": json.dumps(result)}))
except Exception as error:
    print(json.dumps({"status": 0, "body": f"{type(error).__name__}: {error}"}))
