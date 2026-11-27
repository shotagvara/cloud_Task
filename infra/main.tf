terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "= 7.46.2"
    }
  }
}

variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "europe-west3"
}

provider "google" {
  project = var.project_id
  region  = var.region
}

resource "google_storage_bucket" "weather_raw" {
  name                        = "${var.project_id}-weather-raw"
  location                    = var.region
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
}