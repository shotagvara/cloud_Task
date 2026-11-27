import logging
import os
from datetime import datetime, timezone

import functions_framework
import requests
from google.api_core.exceptions import PreconditionFailed
from google.cloud import storage

WEATHER_URL = "https://api.tomorrow.io/v4/weather/realtime"

@functions_framework.http
def ingest_weather(request):
    if request.method != "POST":
        return {"error": "Use POST"}, 405, {"Allow": "POST"}

    scheduled_time = request.headers.get("X-CloudScheduler-ScheduleTime")
    try:
        if scheduled_time:
            run_time = datetime.fromisoformat(scheduled_time)
        else:
            run_time = datetime.now(timezone.utc)
        
        if run_time.tzinfo is None:
            return {"error": "Schedule time must include a timezone"}, 400
        run_time = run_time.astimezone(timezone.utc)
    except ValueError:
        return {"error": "Invalid schedule time"}, 400

    try:
        response = requests.get(
            WEATHER_URL,
            params={"location": "Berlin", "units": "metric"},
            headers={"apikey": os.environ["TOMORROW_IO_API_KEY"]},
            timeout=15,
            allow_redirects=False,
        )
        if response.status_code != 200:
            logging.warning("Tomorrow.io returned HTTP %s", response.status_code)
            return {"error": "Weather API request failed"}, 502
        response.json()
    except requests.RequestException as error:
        logging.warning("Tomorrow.io request failed: %s", type(error).__name__)
        return {"error": "Weather API request failed"}, 502

    object_name = (
        f"bronze/weather/realtime/berlin/{run_time:%Y/%m/%d/%H}/"
        f"{run_time:%Y%m%dT%H%M%S%fZ}.json"
    )
    
    client = storage.Client()
    bucket_name = os.environ["RAW_BUCKET"]
    bucket = client.bucket(bucket_name)
    blob = bucket.blob(object_name)
    

    try:
        blob.upload_from_string(
            response.content,
            content_type="application/json",
            if_generation_match=0,
            timeout=30,
        )
    except PreconditionFailed:
        return {"status": "already_exists", "object": object_name}, 200

    return {"status": "created", "object": object_name}, 201
