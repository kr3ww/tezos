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

variable "preparation_state_bucket" {
  type        = string
  description = "The bucket storing the terraform state of the preparation deployment"
}

variable "preparation_state_prefix" {
  type        = string
  description = "The path in the bucket storing the terraform state of the preparation deployment"
  default     = "preparation-state"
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

variable "hostname" {
  type        = string
  description = "Hostname prefix for instances. Different hostnames are used to facilitate the concurrent execution of independent experiments. This ensures that resources remain distinct and non-conflicting for each experiment."
}

variable "machine_type" {
  type        = string
  description = "Machine type of the VM instance."
  default     = "n1-standard-2"
}

variable "number_of_machines" {
  type        = string
  description = "The target number of running instances for this managed or unmanaged instance group. This value should always be explicitly set unless this resource is attached to an autoscaler, in which case it should never be set."
  default     = 1
}

variable "docker_registry_url" {
  type        = string
  description = "Google docker image registry (artifact registry) URL to authenticate with"
  default     = "europe-west1-docker.pkg.dev"
}

variable "docker_registry_name" {
  type        = string
  description = "The docker registry"
  default     = "docker-registry"
}

variable "dal_image_name" {
  type        = string
  description = "Name of the DAL image (format: 'image:version')"
  default     = "saroupille:latest"
}

variable "base_port" {
  type        = number
  description = "First open port by the firewall"
  default     = 30000
}
