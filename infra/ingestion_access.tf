resource "google_project_service" "ingestion" {
  for_each = toset([
    "artifactregistry.googleapis.com",
    "cloudbuild.googleapis.com",
    "cloudfunctions.googleapis.com",
    "cloudscheduler.googleapis.com",
    "iam.googleapis.com",
    "run.googleapis.com",
    "secretmanager.googleapis.com",
  ])

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_service_account" "weather_ingestion" {
  project      = var.project_id
  account_id   = "weather-ingestion"
  display_name = "Weather ingestion function"

  depends_on = [google_project_service.ingestion["iam.googleapis.com"]]
}

resource "google_secret_manager_secret" "tomorrow_io_api_key" {
  project   = var.project_id
  secret_id = "tomorrow-io-api-key"

  replication {
    auto {}
  }

  depends_on = [google_project_service.ingestion["secretmanager.googleapis.com"]]
}

resource "google_secret_manager_secret_iam_member" "ingestion_key_reader" {
  project   = var.project_id
  secret_id = google_secret_manager_secret.tomorrow_io_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.weather_ingestion.email}"
}

resource "google_storage_bucket_iam_member" "ingestion_raw_writer" {
  bucket = google_storage_bucket.weather_raw.name
  role   = "roles/storage.objectCreator"
  member = "serviceAccount:${google_service_account.weather_ingestion.email}"
}