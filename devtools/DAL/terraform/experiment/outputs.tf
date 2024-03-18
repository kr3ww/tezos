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

output "instance_template_self_link" {
  description = "Self-link of instance template"
  value       = module.vm_instance_template.self_link
}

output "tags" {
  description = "Tags that will be associated with instance(s)"
  value       = module.vm_instance_template.tags
}

output "ssh_addresses" {
  description = "Instances addresses"
  value       = google_compute_address.this[*].address
}

output "internal_addresses" {
  description = "Instances addresses"
  value       = google_compute_address.internal[*].address
}
