resource "google_storage_bucket" "weather_processed" {
  name                        = "${var.project_id}-weather-processed"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
}

resource "google_project_service" "bigquery" {
  project            = var.project_id
  service            = "bigquery.googleapis.com"
  disable_on_destroy = false
}

resource "google_bigquery_dataset" "weather_gold" {
  dataset_id = "weather_gold"
  location   = var.region

  depends_on = [google_project_service.bigquery]
}

resource "google_bigquery_table" "weather_realtime" {
  dataset_id          = google_bigquery_dataset.weather_gold.dataset_id
  table_id            = "weather_realtime"
  deletion_protection = false

  schema = jsonencode([
    { name = "source_object", type = "STRING", mode = "REQUIRED" },
    { name = "event_time", type = "TIMESTAMP", mode = "REQUIRED" },
    { name = "location_name", type = "STRING", mode = "REQUIRED" },
    { name = "location_lat", type = "FLOAT", mode = "NULLABLE" },
    { name = "location_lon", type = "FLOAT", mode = "NULLABLE" },
    { name = "location_type", type = "STRING", mode = "NULLABLE" },
    { name = "ingested_at_utc", type = "TIMESTAMP", mode = "REQUIRED" },
    { name = "weather_temperature", type = "FLOAT", mode = "NULLABLE" },
    { name = "weather_humidity", type = "FLOAT", mode = "NULLABLE" },
    { name = "weather_windSpeed", type = "FLOAT", mode = "NULLABLE" },
    { name = "weather_cloudCover", type = "FLOAT", mode = "NULLABLE" },
    { name = "weather_precipitationProbability", type = "FLOAT", mode = "NULLABLE" }
  ])
}