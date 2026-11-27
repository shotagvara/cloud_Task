resource "google_service_account" "weather_scheduler" {
  project      = var.project_id
  account_id   = "weather-scheduler"
  display_name = "Weather ingestion scheduler"

  depends_on = [google_project_service.ingestion["iam.googleapis.com"]]
}

resource "google_cloud_run_v2_service_iam_member" "scheduler_invoker" {
  project  = var.project_id
  location = var.region
  name     = basename(google_cloudfunctions2_function.weather_ingestion.service_config[0].service)
  role     = "roles/run.invoker"
  member   = google_service_account.weather_scheduler.member
}

resource "google_cloud_scheduler_job" "weather_ingestion" {
  project          = var.project_id
  region           = var.region
  name             = "weather-ingestion-every-10min"
  schedule         = "*/10 * * * *"
  time_zone        = "Etc/UTC"
  attempt_deadline = "120s"

  retry_config {
    retry_count = 2
  }

  http_target {
    uri         = google_cloudfunctions2_function.weather_ingestion.service_config[0].uri
    http_method = "POST"

    oidc_token {
      service_account_email = google_service_account.weather_scheduler.email
      audience              = google_cloudfunctions2_function.weather_ingestion.service_config[0].uri
    }
  }

  depends_on = [
    google_project_service.ingestion["cloudscheduler.googleapis.com"],
    google_cloud_run_v2_service_iam_member.scheduler_invoker,
  ]
}