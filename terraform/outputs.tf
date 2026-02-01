# =======================================================================================
# Outputs for Dynamic Mobile Billboard Advertising Platform
# =======================================================================================

# =======================================================================================
# Service Endpoints
# =======================================================================================

output "cloud_run_service_url" {
  description = "URL of the Cloud Run service"
  value       = google_cloud_run_v2_service.mobile_billboard.uri
}

output "cloud_run_service_name" {
  description = "Name of the Cloud Run service"
  value       = google_cloud_run_v2_service.mobile_billboard.name
}

# =======================================================================================
# Service Accounts
# =======================================================================================

output "cloud_run_service_account_email" {
  description = "Email of the Cloud Run service account"
  value       = google_service_account.cloud_run_sa.email
}

output "truck_device_service_account_email" {
  description = "Email of the truck device service account (use for IoT device authentication)"
  value       = google_service_account.truck_device_sa.email
}

# =======================================================================================
# BigQuery Resources
# =======================================================================================

output "bigquery_dataset_id" {
  description = "BigQuery dataset ID containing demographic data"
  value       = google_bigquery_dataset.demographic_data.dataset_id
}

output "neighborhoods_table_id" {
  description = "Full table ID for neighborhoods table"
  value       = "${var.project_id}.${google_bigquery_dataset.demographic_data.dataset_id}.${google_bigquery_table.neighborhoods.table_id}"
}

output "ad_performance_table_id" {
  description = "Full table ID for ad performance tracking"
  value       = "${var.project_id}.${google_bigquery_dataset.demographic_data.dataset_id}.${google_bigquery_table.ad_performance.table_id}"
}

# =======================================================================================
# Pub/Sub Resources
# =======================================================================================

output "gps_updates_topic" {
  description = "Pub/Sub topic for GPS updates"
  value       = google_pubsub_topic.gps_updates.name
}

output "gps_updates_subscription" {
  description = "Pub/Sub subscription for GPS updates"
  value       = google_pubsub_subscription.gps_updates_sub.name
}

# =======================================================================================
# Storage Resources
# =======================================================================================

output "artifacts_bucket_name" {
  description = "Cloud Storage bucket for artifacts and logs"
  value       = google_storage_bucket.artifacts.name
}

output "artifacts_bucket_url" {
  description = "Cloud Storage bucket URL"
  value       = google_storage_bucket.artifacts.url
}

# =======================================================================================
# Artifact Registry
# =======================================================================================

output "artifact_registry_repository" {
  description = "Artifact Registry repository for container images"
  value       = google_artifact_registry_repository.mobile_billboard.name
}

output "artifact_registry_location" {
  description = "Artifact Registry repository location"
  value       = google_artifact_registry_repository.mobile_billboard.location
}

# =======================================================================================
# Secret Manager
# =======================================================================================

output "maps_api_key_secret_id" {
  description = "Secret Manager secret ID for Google Maps API key"
  value       = google_secret_manager_secret.maps_api_key.secret_id
}

output "maps_api_key_secret_name" {
  description = "Full secret name for Google Maps API key"
  value       = google_secret_manager_secret.maps_api_key.name
}

# =======================================================================================
# Configuration Values
# =======================================================================================

output "gemini_model" {
  description = "Gemini model being used"
  value       = var.gemini_model
}

output "gemini_location" {
  description = "Vertex AI location for Gemini API calls"
  value       = var.gemini_location
}

output "project_id" {
  description = "GCP Project ID"
  value       = var.project_id
}

output "region" {
  description = "GCP region"
  value       = var.region
}

# =======================================================================================
# Quick Start Commands
# =======================================================================================

output "quick_start_commands" {
  description = "Commands to get started with the platform"
  value = {
    # Command to add Maps API key to Secret Manager
    add_maps_api_key = "echo 'YOUR_MAPS_API_KEY' | gcloud secrets versions add ${google_secret_manager_secret.maps_api_key.secret_id} --data-file=-"

    # Command to test the service
    test_service = "curl -X POST ${google_cloud_run_v2_service.mobile_billboard.uri}/generate -H 'Content-Type: application/json' -d '{\"truck_id\": \"TRUCK001\", \"latitude\": 40.7128, \"longitude\": -74.0060}'"

    # Command to view logs
    view_logs = "gcloud logging read \"resource.type=cloud_run_revision AND resource.labels.service_name=${local.service_name}\" --limit 50 --format json"

    # Command to load sample data to BigQuery
    load_sample_data = "bq load --autodetect --source_format=NEWLINE_DELIMITED_JSON ${google_bigquery_dataset.demographic_data.dataset_id}.${google_bigquery_table.neighborhoods.table_id} sample_neighborhoods.json"

    # Command to query ad performance
    query_performance = "bq query --use_legacy_sql=false 'SELECT neighborhood_name, COUNT(*) as ad_count, AVG(generation_time_ms) as avg_time FROM \\`${var.project_id}.${google_bigquery_dataset.demographic_data.dataset_id}.${google_bigquery_table.ad_performance.table_id}\\` WHERE DATE(timestamp) = CURRENT_DATE() GROUP BY neighborhood_name ORDER BY ad_count DESC LIMIT 10'"

    # Command to create service account key for truck devices
    create_truck_key = "gcloud iam service-accounts keys create truck-device-key.json --iam-account=${google_service_account.truck_device_sa.email}"

    # Command to build and push container image
    build_image = "gcloud builds submit --tag ${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.mobile_billboard.repository_id}/mobile-billboard:latest"

    # Command to deploy new revision
    deploy_revision = "gcloud run services update ${google_cloud_run_v2_service.mobile_billboard.name} --region ${var.region} --image ${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.mobile_billboard.repository_id}/mobile-billboard:latest"
  }
}

# =======================================================================================
# Monitoring and Debugging
# =======================================================================================

output "monitoring_dashboard_url" {
  description = "URL to Cloud Monitoring dashboard"
  value       = "https://console.cloud.google.com/monitoring/dashboards?project=${var.project_id}"
}

output "logs_explorer_url" {
  description = "URL to Logs Explorer for the service"
  value       = "https://console.cloud.google.com/logs/query;query=resource.type%3D%22cloud_run_revision%22%0Aresource.labels.service_name%3D%22${local.service_name}%22?project=${var.project_id}"
}

output "bigquery_console_url" {
  description = "URL to BigQuery console"
  value       = "https://console.cloud.google.com/bigquery?project=${var.project_id}&d=${google_bigquery_dataset.demographic_data.dataset_id}"
}

# =======================================================================================
# API Endpoint Documentation
# =======================================================================================

output "api_endpoints" {
  description = "Available API endpoints"
  value = {
    generate_ad          = "${google_cloud_run_v2_service.mobile_billboard.uri}/generate"
    health_check         = "${google_cloud_run_v2_service.mobile_billboard.uri}/health"
    metrics              = "${google_cloud_run_v2_service.mobile_billboard.uri}/metrics"
    admin_aggregate      = "${google_cloud_run_v2_service.mobile_billboard.uri}/admin/aggregate"
    get_neighborhood     = "${google_cloud_run_v2_service.mobile_billboard.uri}/neighborhood"
    update_demographics  = "${google_cloud_run_v2_service.mobile_billboard.uri}/admin/demographics"
  }
}

# =======================================================================================
# Cost Monitoring
# =======================================================================================

output "cost_monitoring_query" {
  description = "BigQuery query to monitor costs"
  value       = <<-EOT
    SELECT
      service.description as service,
      SUM(cost) as total_cost
    FROM `${var.project_id}.billing_export.gcp_billing_export_v1_*`
    WHERE project.id = '${var.project_id}'
      AND _PARTITIONTIME >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY)
    GROUP BY service
    ORDER BY total_cost DESC
  EOT
}