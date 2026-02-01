# =======================================================================================
# Dynamic Location-Aware Digital Advertising Platform
# =======================================================================================
# This Terraform configuration deploys a complete serverless platform for generating
# context-aware advertising content based on real-time GPS location data from mobile
# billboards (trucks). The system integrates with Google Maps API and Gemini AI.
# =======================================================================================

# =======================================================================================
# Local Variables
# =======================================================================================
locals {
  service_name = "mobile-billboard-service"
  labels = {
    application = "dynamic-advertising"
    environment = var.environment
    managed_by  = "terraform"
  }
}

# =======================================================================================
# Enable Required APIs
# =======================================================================================
resource "google_project_service" "required_apis" {
  for_each = toset([
    "run.googleapis.com",              # Cloud Run
    "aiplatform.googleapis.com",       # Vertex AI / Gemini
    "geocoding-backend.googleapis.com", # Geocoding API
    "maps-backend.googleapis.com",     # Maps Platform
    "bigquery.googleapis.com",         # BigQuery
    "secretmanager.googleapis.com",    # Secret Manager
    "cloudscheduler.googleapis.com",   # Cloud Scheduler (for scheduled jobs)
    "pubsub.googleapis.com",           # Pub/Sub (for async processing)
    "logging.googleapis.com",          # Cloud Logging
    "monitoring.googleapis.com",       # Cloud Monitoring
    "cloudbuild.googleapis.com",       # Cloud Build (for container builds)
    "artifactregistry.googleapis.com", # Artifact Registry
    "iam.googleapis.com",              # IAM
  ])

  service            = each.value
  disable_on_destroy = false
}

# =======================================================================================
# Service Accounts
# =======================================================================================

# Service Account for Cloud Run service
resource "google_service_account" "cloud_run_sa" {
  account_id   = "mobile-billboard-run-sa"
  display_name = "Mobile Billboard Cloud Run Service Account"
  description  = "Service account for Cloud Run service handling GPS coordinates and generating ad content"
  depends_on   = [google_project_service.required_apis]
}

# Service Account for truck IoT devices
resource "google_service_account" "truck_device_sa" {
  account_id   = "truck-device-sa"
  display_name = "Truck Device Service Account"
  description  = "Service account for IoT devices on trucks to send GPS data"
  depends_on   = [google_project_service.required_apis]
}

# =======================================================================================
# IAM Roles for Cloud Run Service Account
# =======================================================================================

# BigQuery Data Viewer - to query demographic data
resource "google_project_iam_member" "cloud_run_bigquery_viewer" {
  project = var.project_id
  role    = "roles/bigquery.dataViewer"
  member  = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# BigQuery Job User - to run queries
resource "google_project_iam_member" "cloud_run_bigquery_user" {
  project = var.project_id
  role    = "roles/bigquery.jobUser"
  member  = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# Vertex AI User - to call Gemini API
resource "google_project_iam_member" "cloud_run_vertexai_user" {
  project = var.project_id
  role    = "roles/aiplatform.user"
  member  = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# Secret Manager Accessor - to access API keys
resource "google_project_iam_member" "cloud_run_secret_accessor" {
  project = var.project_id
  role    = "roles/secretmanager.secretAccessor"
  member  = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# Logging Writer - to write logs
resource "google_project_iam_member" "cloud_run_logging_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# Monitoring Metric Writer - to write custom metrics
resource "google_project_iam_member" "cloud_run_monitoring_writer" {
  project = var.project_id
  role    = "roles/monitoring.metricWriter"
  member  = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# =======================================================================================
# IAM Roles for Truck Device Service Account
# =======================================================================================

# Cloud Run Invoker - to invoke the Cloud Run service
resource "google_project_iam_member" "truck_device_run_invoker" {
  project = var.project_id
  role    = "roles/run.invoker"
  member  = "serviceAccount:${google_service_account.truck_device_sa.email}"
}

# =======================================================================================
# Secret Manager - Store API Keys
# =======================================================================================

# Google Maps API Key
resource "google_secret_manager_secret" "maps_api_key" {
  secret_id = "maps-api-key"

  replication {
    auto {}
  }

  labels     = local.labels
  depends_on = [google_project_service.required_apis]
}

# Note: You need to manually add the API key version
# gcloud secrets versions add maps-api-key --data-file=- <<< "YOUR_MAPS_API_KEY"

resource "google_secret_manager_secret_iam_member" "maps_api_key_access" {
  secret_id = google_secret_manager_secret.maps_api_key.secret_id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.cloud_run_sa.email}"
}

# =======================================================================================
# BigQuery Dataset and Tables
# =======================================================================================

# Dataset for demographic and location data
resource "google_bigquery_dataset" "demographic_data" {
  dataset_id    = "demographic_data"
  friendly_name = "Demographic and Location Data"
  description   = "Stores demographic information, local interests, and neighborhood characteristics"
  location      = var.bigquery_location
  labels        = local.labels
  depends_on    = [google_project_service.required_apis]

  access {
    role          = "OWNER"
    user_by_email = google_service_account.cloud_run_sa.email
  }

  access {
    role          = "READER"
    special_group = "projectReaders"
  }
}

# Neighborhoods table - contains demographic and interest data
resource "google_bigquery_table" "neighborhoods" {
  dataset_id          = google_bigquery_dataset.demographic_data.dataset_id
  table_id            = "neighborhoods"
  deletion_protection = false

  labels = local.labels

  schema = jsonencode([
    {
      name        = "neighborhood_id"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "Unique identifier for the neighborhood"
    },
    {
      name        = "neighborhood_name"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "Name of the neighborhood"
    },
    {
      name        = "city"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "City name"
    },
    {
      name        = "state"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "State or province"
    },
    {
      name        = "zip_code"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "Postal code"
    },
    {
      name        = "latitude"
      type        = "FLOAT"
      mode        = "REQUIRED"
      description = "Latitude coordinate"
    },
    {
      name        = "longitude"
      type        = "FLOAT"
      mode        = "REQUIRED"
      description = "Longitude coordinate"
    },
    {
      name        = "population"
      type        = "INTEGER"
      mode        = "NULLABLE"
      description = "Total population"
    },
    {
      name        = "median_age"
      type        = "FLOAT"
      mode        = "NULLABLE"
      description = "Median age of residents"
    },
    {
      name        = "median_income"
      type        = "INTEGER"
      mode        = "NULLABLE"
      description = "Median household income"
    },
    {
      name        = "primary_demographic"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "Primary demographic segment (e.g., 'young families', 'professionals', 'retirees')"
    },
    {
      name        = "local_interests"
      type        = "STRING"
      mode        = "REPEATED"
      description = "Array of local interests and characteristics"
    },
    {
      name        = "key_landmarks"
      type        = "STRING"
      mode        = "REPEATED"
      description = "Notable landmarks in the area"
    },
    {
      name        = "business_density"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "Business density level (low, medium, high)"
    },
    {
      name        = "updated_at"
      type        = "TIMESTAMP"
      mode        = "NULLABLE"
      description = "Last update timestamp"
    }
  ])
}

# Ad performance tracking table
resource "google_bigquery_table" "ad_performance" {
  dataset_id          = google_bigquery_dataset.demographic_data.dataset_id
  table_id            = "ad_performance"
  deletion_protection = false

  labels = local.labels

  schema = jsonencode([
    {
      name        = "ad_id"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "Unique identifier for the ad instance"
    },
    {
      name        = "truck_id"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "Truck identifier"
    },
    {
      name        = "timestamp"
      type        = "TIMESTAMP"
      mode        = "REQUIRED"
      description = "When the ad was displayed"
    },
    {
      name        = "latitude"
      type        = "FLOAT"
      mode        = "REQUIRED"
      description = "GPS latitude"
    },
    {
      name        = "longitude"
      type        = "FLOAT"
      mode        = "REQUIRED"
      description = "GPS longitude"
    },
    {
      name        = "neighborhood_name"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "Identified neighborhood"
    },
    {
      name        = "city"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "City name"
    },
    {
      name        = "ad_content"
      type        = "STRING"
      mode        = "REQUIRED"
      description = "The generated ad headline"
    },
    {
      name        = "prompt_used"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "Prompt sent to Gemini"
    },
    {
      name        = "primary_demographic"
      type        = "STRING"
      mode        = "NULLABLE"
      description = "Target demographic for this ad"
    },
    {
      name        = "generation_time_ms"
      type        = "INTEGER"
      mode        = "NULLABLE"
      description = "Time taken to generate the ad in milliseconds"
    }
  ])

  # Enable time partitioning for cost efficiency
  time_partitioning {
    type  = "DAY"
    field = "timestamp"
  }
}

# =======================================================================================
# Pub/Sub Topic for GPS Updates (Optional - for async processing)
# =======================================================================================

resource "google_pubsub_topic" "gps_updates" {
  name       = "gps-updates"
  labels     = local.labels
  depends_on = [google_project_service.required_apis]

  message_retention_duration = "86400s" # 24 hours
}

resource "google_pubsub_subscription" "gps_updates_sub" {
  name  = "gps-updates-subscription"
  topic = google_pubsub_topic.gps_updates.name

  labels = local.labels

  # Acknowledge deadline
  ack_deadline_seconds = 20

  # Retry policy
  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "600s"
  }

  # Dead letter policy
  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.gps_updates_dlq.id
    max_delivery_attempts = 5
  }

  depends_on = [google_pubsub_topic.gps_updates_dlq]
}

# Dead letter queue for failed messages
resource "google_pubsub_topic" "gps_updates_dlq" {
  name       = "gps-updates-dlq"
  labels     = local.labels
  depends_on = [google_project_service.required_apis]
}

# =======================================================================================
# Cloud Storage Bucket for Artifacts
# =======================================================================================

resource "google_storage_bucket" "artifacts" {
  name          = "${var.project_id}-billboard-artifacts"
  location      = var.region
  force_destroy = true
  labels        = local.labels
  depends_on    = [google_project_service.required_apis]

  uniform_bucket_level_access = true

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      age = 30
    }
    action {
      type = "Delete"
    }
  }
}

# =======================================================================================
# Artifact Registry for Container Images
# =======================================================================================

resource "google_artifact_registry_repository" "mobile_billboard" {
  location      = var.region
  repository_id = "mobile-billboard"
  description   = "Docker repository for mobile billboard service"
  format        = "DOCKER"
  labels        = local.labels
  depends_on    = [google_project_service.required_apis]
}

# =======================================================================================
# Cloud Run Service
# =======================================================================================

resource "google_cloud_run_v2_service" "mobile_billboard" {
  name     = local.service_name
  location = var.region
  labels   = local.labels

  depends_on = [
    google_project_service.required_apis,
    google_service_account.cloud_run_sa,
    google_project_iam_member.cloud_run_bigquery_viewer,
    google_project_iam_member.cloud_run_bigquery_user,
    google_project_iam_member.cloud_run_vertexai_user,
    google_project_iam_member.cloud_run_secret_accessor
  ]

  template {
    service_account = google_service_account.cloud_run_sa.email

    scaling {
      min_instance_count = var.min_instances
      max_instance_count = var.max_instances
    }

    containers {
      # Replace with your actual container image
      image = var.container_image

      env {
        name  = "PROJECT_ID"
        value = var.project_id
      }

      env {
        name  = "BIGQUERY_DATASET"
        value = google_bigquery_dataset.demographic_data.dataset_id
      }

      env {
        name  = "NEIGHBORHOODS_TABLE"
        value = google_bigquery_table.neighborhoods.table_id
      }

      env {
        name  = "AD_PERFORMANCE_TABLE"
        value = google_bigquery_table.ad_performance.table_id
      }

      env {
        name  = "GEMINI_MODEL"
        value = var.gemini_model
      }

      env {
        name  = "GEMINI_LOCATION"
        value = var.gemini_location
      }

      env {
        name  = "LOG_LEVEL"
        value = var.log_level
      }

      env {
        name = "MAPS_API_KEY"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.maps_api_key.secret_id
            version = "latest"
          }
        }
      }

      resources {
        limits = {
          cpu    = var.cloud_run_cpu
          memory = var.cloud_run_memory
        }
        cpu_idle          = true
        startup_cpu_boost = true
      }

      ports {
        container_port = 8080
      }

      # Startup probe
      startup_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        initial_delay_seconds = 0
        timeout_seconds       = 1
        period_seconds        = 3
        failure_threshold     = 10
      }

      # Liveness probe
      liveness_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        initial_delay_seconds = 30
        timeout_seconds       = 1
        period_seconds        = 10
        failure_threshold     = 3
      }
    }

    timeout = "300s" # 5 minutes max request timeout

    # VPC Connector for private resources (if needed)
    # vpc_access {
    #   connector = google_vpc_access_connector.connector.id
    #   egress    = "PRIVATE_RANGES_ONLY"
    # }
  }

  traffic {
    type    = "TRAFFIC_TARGET_ALLOCATION_TYPE_LATEST"
    percent = 100
  }
}

# =======================================================================================
# Cloud Run IAM - Allow authenticated invocations
# =======================================================================================

# Allow truck devices to invoke the service
resource "google_cloud_run_v2_service_iam_member" "truck_invoker" {
  location = google_cloud_run_v2_service.mobile_billboard.location
  name     = google_cloud_run_v2_service.mobile_billboard.name
  role     = "roles/run.invoker"
  member   = "serviceAccount:${google_service_account.truck_device_sa.email}"
}

# Optional: Allow unauthenticated invocations for testing
# WARNING: Remove this in production!
resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  count    = var.allow_unauthenticated ? 1 : 0
  location = google_cloud_run_v2_service.mobile_billboard.location
  name     = google_cloud_run_v2_service.mobile_billboard.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# =======================================================================================
# Cloud Monitoring - Alerts and Dashboards
# =======================================================================================

# Alert Policy for high error rate
resource "google_monitoring_alert_policy" "high_error_rate" {
  display_name = "Mobile Billboard - High Error Rate"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "Error rate > 5%"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.service_name}\" AND metric.type=\"run.googleapis.com/request_count\" AND metric.labels.response_code_class=\"5xx\""
      duration        = "60s"
      comparison      = "COMPARISON_GT"
      threshold_value = 5

      aggregations {
        alignment_period   = "60s"
        per_series_aligner = "ALIGN_RATE"
      }
    }
  }

  notification_channels = var.notification_channels

  alert_strategy {
    auto_close = "1800s"
  }

  documentation {
    content   = "The error rate for mobile billboard service has exceeded 5% in the last minute."
    mime_type = "text/markdown"
  }
}

# Alert Policy for high latency
resource "google_monitoring_alert_policy" "high_latency" {
  display_name = "Mobile Billboard - High Latency"
  combiner     = "OR"
  enabled      = true

  conditions {
    display_name = "95th percentile latency > 2s"

    condition_threshold {
      filter          = "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${local.service_name}\" AND metric.type=\"run.googleapis.com/request_latencies\""
      duration        = "300s"
      comparison      = "COMPARISON_GT"
      threshold_value = 2000 # 2 seconds in milliseconds

      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_DELTA"
        cross_series_reducer = "REDUCE_PERCENTILE_95"
        group_by_fields      = ["resource.service_name"]
      }
    }
  }

  notification_channels = var.notification_channels

  alert_strategy {
    auto_close = "1800s"
  }

  documentation {
    content   = "The 95th percentile latency for mobile billboard service has exceeded 2 seconds."
    mime_type = "text/markdown"
  }
}

# =======================================================================================
# Logging Sink (Optional - for long-term log retention)
# =======================================================================================

resource "google_logging_project_sink" "mobile_billboard_logs" {
  name        = "mobile-billboard-logs-sink"
  destination = "storage.googleapis.com/${google_storage_bucket.artifacts.name}"

  filter = <<-EOT
    resource.type="cloud_run_revision"
    resource.labels.service_name="${local.service_name}"
  EOT

  unique_writer_identity = true
}

# Grant the log sink write permissions to the bucket
resource "google_storage_bucket_iam_member" "log_sink_writer" {
  bucket = google_storage_bucket.artifacts.name
  role   = "roles/storage.objectCreator"
  member = google_logging_project_sink.mobile_billboard_logs.writer_identity
}

# =======================================================================================
# Cloud Scheduler Job (Optional - for periodic tasks)
# =======================================================================================

# Example: Periodic cleanup or aggregation job
resource "google_cloud_scheduler_job" "daily_aggregation" {
  name             = "daily-ad-performance-aggregation"
  description      = "Daily aggregation of ad performance metrics"
  schedule         = "0 2 * * *" # 2 AM daily
  time_zone        = var.timezone
  attempt_deadline = "320s"

  http_target {
    http_method = "POST"
    uri         = "${google_cloud_run_v2_service.mobile_billboard.uri}/admin/aggregate"

    oidc_token {
      service_account_email = google_service_account.cloud_run_sa.email
    }
  }

  depends_on = [google_project_service.required_apis]
}

# =======================================================================================
# VPC Connector (Optional - for private VPC access)
# =======================================================================================

# Uncomment if you need to access resources in a VPC
# resource "google_vpc_access_connector" "connector" {
#   name          = "mobile-billboard-connector"
#   region        = var.region
#   ip_cidr_range = "10.8.0.0/28"
#   network       = "default"
#   machine_type  = "e2-micro"
#   min_instances = 2
#   max_instances = 3
# }