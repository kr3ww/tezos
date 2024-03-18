variable "project_url" {
  type        = string
  description = "GitLab - The HTTPS address of the project"
  default     = "https://gitlab.com/tezos/tezos/"
}

variable "project_id" {
  type        = string
  description = "The GCP project ID"
  default     = "nl-dal"
}

variable "experiment_name" {
  type        = string
  description = "Name used to identify the experiment"
  default     = "test"
}

variable "region" {
  type        = string
  description = "The GCP region where the unmanaged instance group resides."
  default     = "europe-west1"
}

variable "zone" {
  type        = string
  description = "Set this variable to force a particular zone within the region"
  default     = "europe-west1-c"
}
