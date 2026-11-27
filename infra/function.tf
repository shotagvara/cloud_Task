data "google_project" "weather" {
  project_id = var.project_id
}

resource "google_project_service" "function_logging" {
  project            = var.project_id
  service            = "logging.googleapis.com"
  disable_on_destroy = false
}

resource "google_storage_bucket" "function_source" {
  name                        = "${var.project_id}-weather-function-source"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
}

resource "google_storage_bucket_object" "ingestion_archive" {
  name         = "ingestion/${filesha256("${path.module}/weather-ingestion.zip")}.zip"
  bucket       = google_storage_bucket.function_source.name
  source       = "${path.module}/weather-ingestion.zip"
  content_type = "application/zip"

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_artifact_registry_repository" "function_images" {
  project       = var.project_id
  location      = var.region
  repository_id = "weather-functions"
  format        = "DOCKER"

  depends_on = [google_project_service.ingestion["artifactregistry.googleapis.com"]]
}

resource "google_service_account" "weather_build" {
  project      = var.project_id
  account_id   = "weather-build"
  display_name = "Weather function build"

  depends_on = [google_project_service.ingestion["iam.googleapis.com"]]
}

resource "google_artifact_registry_repository_iam_member" "build_image_writer" {
  project    = var.project_id
  location   = var.region
  repository = google_artifact_registry_repository.function_images.repository_id
  role       = "roles/artifactregistry.writer"
  member     = google_service_account.weather_build.member
}

resource "google_project_iam_member" "build_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = google_service_account.weather_build.member
}

resource "google_project_iam_member" "build_source_reader" {
  project = var.project_id
  role    = "roles/storage.objectViewer"
  member  = google_service_account.weather_build.member

  condition {
    title      = "weather-function-source-objects"
    expression = <<-CEL
      resource.type == "storage.googleapis.com/Object" && (
        resource.name.startsWith("projects/_/buckets/${google_storage_bucket.function_source.name}/objects/") ||
        resource.name.startsWith("projects/_/buckets/gcf-v2-sources-${data.google_project.weather.number}-${var.region}/objects/") ||
        resource.name.startsWith("projects/_/buckets/gcf-v2-uploads-")
      )
    CEL
  }
}

resource "google_cloudfunctions2_function" "weather_ingestion" {
  project  = var.project_id
  name     = "weather-ingestion"
  location = var.region

  build_config {
    runtime           = "python312"
    entry_point       = "ingest_weather"
    service_account   = google_service_account.weather_build.name
    docker_repository = google_artifact_registry_repository.function_images.id

    source {
      storage_source {
        bucket     = google_storage_bucket.function_source.name
        object     = google_storage_bucket_object.ingestion_archive.name
        generation = google_storage_bucket_object.ingestion_archive.generation
      }
    }
  }

  service_config {
    available_memory      = "256M"
    timeout_seconds       = 60
    max_instance_count    = 1
    service_account_email = google_service_account.weather_ingestion.email

    environment_variables = {
      RAW_BUCKET = google_storage_bucket.weather_raw.name
    }

    secret_environment_variables {
      key        = "TOMORROW_IO_API_KEY"
      project_id = data.google_project.weather.number
      secret     = google_secret_manager_secret.tomorrow_io_api_key.secret_id
      version    = "2"
    }
  }

  depends_on = [
    google_project_service.function_logging,
    google_project_service.ingestion,
    google_artifact_registry_repository_iam_member.build_image_writer,
    google_project_iam_member.build_log_writer,
    google_project_iam_member.build_source_reader,
    google_secret_manager_secret_iam_member.ingestion_key_reader,
    google_storage_bucket_iam_member.ingestion_raw_writer,
  ]
}