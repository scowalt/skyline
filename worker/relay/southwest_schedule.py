import json

number, date, origin, destination = args
url = (
    "https://www.southwest.com/air/flight-status/results.html"
    f"?departureDate={date}&originationAirportCode={origin}&destinationAirportCode={destination}"
)


def matching(body):
    for result in ((body.get("data") or {}).get("searchResults") or []):
        details = result.get("details") or []
        if result.get("flightNumbers") != [number] or len(details) != 1:
            continue
        leg = details[0]
        stop = leg.get("flightStatusStopDetail") or {}
        if (
            leg.get("originationAirportCode") == origin
            and leg.get("destinationAirportCode") == destination
            and stop.get("departureDate") == date
            and stop.get("operatingCarrierCode") == "WN"
        ):
            return {"flight": leg}
    return None


try:
    with page.expect_response(lambda response: response.url.endswith("/air-operations/air/flights/status"), timeout=60000) as captured:
        page.goto(url, wait_until="domcontentloaded")
    response = captured.value
    if response.status != 200:
        print(json.dumps({"status": response.status, "body": ""}))
    else:
        result = matching(response.json())
        print(json.dumps({"status": 404, "body": ""} if result is None else {"status": 200, "body": json.dumps(result)}))
except Exception as error:
    print(json.dumps({"status": 0, "body": f"{type(error).__name__}: {error}"}))
