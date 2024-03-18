output "project_url" {
  description = "GitLab - The HTTPS address of the project"
  value       = var.project_url
}

output "project_id" {
  description = "The GCP project ID"
  value       = var.project_id
}

output "region" {
  description = "The GCP region where the unmanaged instance group resides."
  value       = var.region
}

output "experiment_id" {
  description = "ID to identify the deployment."
  value       = local.experiment_id
}

output "network_name" {
  description = "The name of the created VPC"
  value       = google_compute_network.this.name
}

output "network_self_link" {
  description = "The self_link of the created VPC"
  value       = google_compute_network.this.self_link
}

output "subnet_name" {
  description = "The name of the created subnet"
  value       = google_compute_subnetwork.this.name
}

output "subnet_self_link" {
  description = "The self_link of the created subnet"
  value       = google_compute_subnetwork.this.self_link
}

output "service_account_email" {
  description = "Email for the generated service account"
  value       = google_service_account.this.email
}
