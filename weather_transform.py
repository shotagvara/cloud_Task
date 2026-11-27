import json
from datetime import datetime
from io import StringIO
import logging
import csv



limits = {
    "temperature": (-90, 70),
    "humidity": (0, 100),
    "windSpeed": (0, 150),
    "cloudCover": (0, 100),
    "precipitationProbability": (0, 100),
}


def areinstances(expected_type, *objects):
    return all(isinstance(obj, expected_type) for obj in objects)


def flatten_weather(payload, source_object, ingested_at_utc):
    if not isinstance(payload, dict):
        raise ValueError("payload must be a JSON object")

    data = payload.get("data")
    location = payload.get("location")
    if not areinstances(dict, data, location):
        raise ValueError("data and location must be JSON objects")

    values = data.get("values")
    if not isinstance(values, dict):
        raise ValueError("data.values must be a JSON object")

    location_name = location.get("name")
    if not isinstance(location_name, str) or not location_name.strip():
        raise ValueError("location.name must be a non-empty string")

    event_time = data.get("time")
    if not isinstance(event_time, str):
        raise ValueError("data.time must be a string")

    parsed_time = datetime.fromisoformat(event_time.replace("Z", "+00:00"))
    if parsed_time.tzinfo is None:
        raise ValueError("data.time must include a timezone")

    for field, bounds in limits.items():
        lower = bounds[0]
        upper = bounds[1]

        if field not in values:
            continue

        value = values[field]
        if type(value) not in (int, float):
            raise ValueError(f"{field} must be a number")

        if not lower <= value <= upper:
            raise ValueError(f"{field} must be between {lower} and {upper}")

    return {
        "source_object": source_object,
        "event_time": event_time,
        "location_name": location_name,
        "location_lat": location.get("lat"),
        "location_lon": location.get("lon"),
        "location_type": location.get("type"),
        "ingested_at_utc": ingested_at_utc,
        "weather_temperature": values.get("temperature"),
        "weather_humidity": values.get("humidity"),
        "weather_windSpeed": values.get("windSpeed"),
        "weather_cloudCover": values.get("cloudCover"),
        "weather_precipitationProbability": values.get("precipitationProbability"),
    }

def collect_weather_rows(records, ingested_at_utc):
    seen = set()
    rows = []

    for source_object, payload in records:
        try:
            row = flatten_weather(payload, source_object, ingested_at_utc)
        except ValueError as error:
            logging.warning("Skipping %s: %s", source_object, error)
            continue


        key = (row["location_name"], row["event_time"])
        if (key in seen):
            continue

        seen.add(key)
        rows.append(row)

    if not rows:
        raise ValueError("No valid weather records")

    return rows


def rows_to_csv(rows):
    output = StringIO()
    columns = list(rows[0])
    writer = csv.DictWriter(output, fieldnames=columns)
    writer.writeheader()
    writer.writerows(rows)

    return output.getvalue()


if __name__ == "__main__":
    with open("sample_weather.json", encoding="utf-8") as f:
        weather = json.load(f)

        records = [
                ("bad.json", None), 
                ("first.json", weather), 
                ("second.json", weather)
            ]
        
        rows = collect_weather_rows(records, "2026-11-23T11:24:00Z")
        print(rows_to_csv(rows))
        print(len(rows), rows[0]["source_object"])