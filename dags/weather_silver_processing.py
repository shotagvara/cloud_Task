import json
import logging

from airflow.providers.google.cloud.transfers.gcs_to_bigquery import GCSToBigQueryOperator
from airflow.sdk import dag, task, Param, get_current_context
from google.cloud import storage
from weather_transform import collect_weather_rows, rows_to_csv
from datetime import datetime, timezone, timedelta


bucket_name = "project-99680210-b544-430f-8a3-weather-raw"
silver_bucket_name = "project-99680210-b544-430f-8a3-weather-processed"

logger = logging.getLogger(__name__)

@dag(
    schedule=None,
    params={"source_path": Param(None, type=["null", "string"])},
    catchup=False
)
def weather_silver_processing():
    @task
    def check_pipeline():
        logger.info("Weather pipeline is ready")

    @task
    def list_bronze_files():
        context = get_current_context()
        source_path = (context["params"]["source_path"] or "").strip()

        if source_path:
            prefix = source_path.rstrip("/") + "/"
        else:
            run_time_utc = context["dag_run"].run_after.astimezone(timezone.utc)
            current_hour = run_time_utc.replace(minute=0, second=0, microsecond=0)
            previous_hour = current_hour - timedelta(hours=1)
            prefix = f"bronze/weather/realtime/berlin/{previous_hour:%Y/%m/%d/%H}/"

        logger.info("Reading Bronze prefix: %s", prefix)
        client = storage.Client()
        result = client.list_blobs(bucket_name, prefix=prefix)
        records = list()
        for blob in result:
            if blob.name.endswith(".json"):
                payload = json.loads(blob.download_as_text())
                records.append((blob.name, payload))
                logger.info(f"Read {blob.name} with fields {list(payload.keys())}")
                
        run_time = datetime.now(timezone.utc)
        ingested_at_utc = run_time.isoformat()
        run_ts = run_time.strftime("%Y%m%dT%H%M%S%fZ")

        silver_prefix = "silver/" + prefix.removeprefix("bronze/")
        silver_object_name = f"{silver_prefix}{run_ts}.csv"
        rows = collect_weather_rows(records, ingested_at_utc)
        csv_text = rows_to_csv(rows)

        silver_bucket = client.bucket(silver_bucket_name)
        silver_blob = silver_bucket.blob(silver_object_name)
        silver_blob.upload_from_string(csv_text, content_type="text/csv")

        logger.info(
            "Uploaded %d rows to gs://%s/%s",
            len(rows),
            silver_bucket_name,
            silver_object_name,
        )
        return silver_object_name



    silver_object = list_bronze_files()

    load_silver_to_bigquery = GCSToBigQueryOperator(
        task_id="load_silver_to_bigquery",
        bucket=silver_bucket_name,
        source_objects=[silver_object],
        destination_project_dataset_table=(
            "project-99680210-b544-430f-8a3.weather_gold.weather_realtime"
        ),
        source_format="CSV",
        skip_leading_rows=1,
        create_disposition="CREATE_NEVER",
        write_disposition="WRITE_APPEND",
        autodetect=None,
        location="europe-west3",
        gcp_conn_id="google_cloud_default",
    )

    check_pipeline() >> silver_object >> load_silver_to_bigquery

weather_silver_processing()