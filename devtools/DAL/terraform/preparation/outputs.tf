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

output "monitoring_address" {
  value       = google_compute_address.this.address
  description = "IP address of the monitoring instance."
}

output "user" {
  value       = local.user
  description = "User used in Prometheus and Grafana."
  sensitive   = true
}

output "password" {
  value       = local.password
  description = "Authentication Password"
  sensitive   = true
}

output "password_bcrypt" {
  value       = local.password_bcrypt
  description = "Password used in Prometheus and Grafana (bcrypt)."
  sensitive   = true
}
