variable "airflow_operator_email" {
  type        = string
  description = "Google account used to run Airflow locally"

  validation {
    condition     = can(regex("^[^@ ]+@[^@ ]+$", var.airflow_operator_email))
    error_message = "Provide the Google account email."
  }
}

resource "google_project_service" "airflow_credentials" {
  project            = var.project_id
  service            = "iamcredentials.googleapis.com"
  disable_on_destroy = false
}

resource "google_service_account" "weather_airflow" {
  project      = var.project_id
  account_id   = "weather-airflow"
  display_name = "Local weather Airflow"

  depends_on = [google_project_service.ingestion["iam.googleapis.com"]]
}

resource "google_service_account_iam_member" "airflow_operator" {
  service_account_id = google_service_account.weather_airflow.name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = "user:${var.airflow_operator_email}"
}

resource "google_storage_bucket_iam_member" "airflow_bronze_reader" {
  bucket = google_storage_bucket.weather_raw.name
  role   = "roles/storage.objectViewer"
  member = google_service_account.weather_airflow.member
}

resource "google_project_iam_custom_role" "airflow_silver_access" {
  project = var.project_id
  role_id = "weatherSilverObjects"
  title   = "Weather Silver object access"

  permissions = [
    "storage.buckets.get",
    "storage.objects.create",
    "storage.objects.get",
  ]
}

resource "google_storage_bucket_iam_member" "airflow_silver_access" {
  bucket = google_storage_bucket.weather_processed.name
  role   = google_project_iam_custom_role.airflow_silver_access.name
  member = google_service_account.weather_airflow.member
}

resource "google_project_iam_member" "airflow_bigquery_jobs" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = google_service_account.weather_airflow.member
}

resource "google_bigquery_table_iam_member" "airflow_gold_writer" {
  project    = var.project_id
  dataset_id = google_bigquery_table.weather_realtime.dataset_id
  table_id   = google_bigquery_table.weather_realtime.table_id
  role       = "roles/bigquery.dataEditor"
  member     = google_service_account.weather_airflow.member
}
