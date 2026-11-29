import json

number, date = args
try:
    with page.expect_response(lambda response: "flight-status/details" in response.url, timeout=30000) as captured:
        page.goto(f"https://www.delta.com/flightstatus/{number}/{number}/{date}", wait_until="domcontentloaded")
    response = captured.value
    print(json.dumps({"status": response.status, "body": response.text()}))
except Exception as error:
    print(json.dumps({"status": 0, "body": f"{type(error).__name__}: {error}"}))
