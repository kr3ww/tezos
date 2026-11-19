# Inputs values that can be modified by the user
variable "region" {
  type        = string
  description = "The GCP region where the unmanaged instance group resides."
  default     = "europe-west1"
}

variable "zone" {
  type        = string
  description = "Set this variable to force a particular zone within the region"
  default     = "europe-west1-b"
}

variable "machine_type" {
  type        = string
  description = "Machine type of the VM instance."
}

variable "disk_type" {
  type        = string
  description = "Disk type of the VM instance."
  default     = "pd-ssd"
}

variable "disk_size_gb" {
  type        = number
  description = "Disk size of the VM instance in GB."
  default     = 200
}

variable "number_of_vms" {
  type        = number
  description = "The target number of running VM."
  default     = 1
}

variable "base_port" {
  type        = number
  description = "First open port by the firewall"
  default     = 30000
}

variable "ports_per_vm" {
  type        = number
  description = "Number of port opened by the firewall"
  default     = 50
}

variable "project_id" {
  type        = string
  description = "Your project ID"
}

variable "docker_image" {
  type        = string
  description = "Docker image used by the VM"
  default     = null
}

variable "max_run_duration" {
  type        = number
  description = "Default maximum duration of a VM (seconds)"
  default     = null
}

variable "os" {
  type        = string
  description = "Os description of the machine (default is cos). Possible value: cos, debian, archlinux"
  default     = "cos"

  validation {
    condition     = contains(["cos", "debian"], var.os)
    error_message = "The os value must be one of 'cos' or 'debian'"
  }
}

variable "prometheus_port" {
  type        = number
  description = "Port used by the Prometheus instance."
  default     = 9090
}

# Those values should not be modified
locals {
  artifact_registry = "europe-west1-docker.pkg.dev"

  os_image_map = {
    "cos"    = data.google_compute_image.cos.self_link
    "debian" = data.google_compute_image.debian.self_link
  }
}

terraform {
  required_version = "~> 1.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
  }

  backend "gcs" {
    # Generic bucket state that contains all the states for all the
    # workspaces
    bucket = "dal-tfstate"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
  zone    = var.zone
}

# A service account must be associated with a VM
resource "google_service_account" "default" {
  account_id   = "${terraform.workspace}-id"
  display_name = terraform.workspace
}

# We want the service account to be able to fetch docker image from
# the docker registry
resource "google_project_iam_member" "artifact_registry_reader" {
  project = var.project_id
  role    = "roles/artifactregistry.reader"
  member  = "serviceAccount:${google_service_account.default.email}"
}

# Run the docker image once the machine is up.
#
# GCP discontinued the container startup agent (konlet) that used to
# read the [gce-container-declaration] metadata: instance templates
# carrying it are now rejected. Following
# https://cloud.google.com/compute/docs/containers/migrate-containers,
# the container is started by a systemd unit written by cloud-init,
# which Container-Optimized OS (COS) runs from the [user-data]
# metadata.
#
# The unit reproduces what konlet used to do:
# - the container runs privileged, on the host network;
# - the host firewall of COS accepts incoming TCP connections (konlet
#   opened it, otherwise only SSH is accepted). The VPC firewall below
#   still restricts the reachable ports;
# - the container is restarted if it stops.
locals {
  container_name = "tezt-cloud"

  # Host paths mounted at the same location in the container.
  # - /var/run/docker.sock: in proxy mode, the docker image runs
  #   another docker image;
  # - the /tmp directories give the services (website, Prometheus,
  #   Grafana, Alert manager, OpenTelemetry, Nginx) access to the
  #   files written from the docker image.
  container_volumes = [
    "/var/run/docker.sock",
    "/tmp/website",
    "/tmp/prometheus",
    "/tmp/grafana",
    "/tmp/alert_manager",
    "/tmp/otel",
    "/tmp/nginx",
  ]

  container_volume_args = join(" ", [for path in local.container_volumes : "-v ${path}:${path}"])

  # [docker_image] is not provided by commands that do not deploy
  # anything (e.g. [refresh] and [destroy]), but the template below
  # must still be evaluated.
  docker_image = var.docker_image == null ? "" : var.docker_image

  cloud_init = <<-EOT
    #cloud-config

    write_files:
    - path: /etc/systemd/system/${local.container_name}.service
      permissions: '0644'
      owner: root
      content: |
        [Unit]
        Description=tezt-cloud docker container
        Wants=gcr-online.target docker.service
        After=gcr-online.target docker.service

        [Service]
        Environment="HOME=/home/${local.container_name}"
        ExecStartPre=/usr/bin/docker-credential-gcr configure-docker --registries=${local.artifact_registry}
        ExecStartPre=-/usr/bin/docker rm -f ${local.container_name}
        ExecStart=/usr/bin/docker run --name=${local.container_name} --privileged --network=host ${local.container_volume_args} ${local.docker_image}
        ExecStop=/usr/bin/docker stop ${local.container_name}
        Restart=always
        RestartSec=5

    runcmd:
    - iptables -w -A INPUT -p tcp -j ACCEPT
    - systemctl daemon-reload
    - systemctl start ${local.container_name}.service
  EOT
}

# When running a VM, it must be associated with a Virtual Private
# Cloud (VPC). A VPC is made of subnetworks (generally per region).
# For this experiments, we want the VM to be reached from the internet
# and also initiates connections.  To do so, we create a simple VPC
# with a single subnetwork.

resource "google_compute_network" "default" {
  name                    = "${terraform.workspace}-vpc"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "default" {
  name          = "${terraform.workspace}-subnet"
  network       = google_compute_network.default.self_link
  region        = var.region
  ip_cidr_range = "10.10.0.0/16"
}


# This enables each VM to get an external IP address (accessible from
# the internet).  Using [count] we create as many addresses as there
# are machines. We ensure to give them a unique name.
resource "google_compute_address" "default" {
  count        = var.number_of_vms
  name         = format("${terraform.workspace}-%02d", count.index)
  address_type = "EXTERNAL"

  # See https://cloud.google.com/network-tiers/docs/set-network-tier
  network_tier = "PREMIUM"

  region = var.region
}


# By default, the firewall blocks outbounds and inbounds connections.
# We define a set of rules that should be enough for our experiments
resource "google_compute_firewall" "default" {
  name    = "${terraform.workspace}-firewall"
  network = google_compute_network.default.self_link

  # Rule to enablle ssh
  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  # Define a plage of ports accessible from the internet for Octez
  # binaries
  allow {
    protocol = "tcp"
    ports    = ["${var.base_port}-${var.base_port + var.ports_per_vm}"]
  }

  # Data ingestion ports: always open (agents send data to orchestrator)
  # 4317 used by Otel collector to receive observability data via gRPC
  # 55681 used by Otel collector to receive observability data via JSON
  # 14250 used by Jaeger to accept data over gRPC.
  allow {
    protocol = "tcp"
    ports    = ["4317", "14250", "55681"]
  }

  # Rule to enable static page web access
  allow {
    protocol = "tcp"
    ports    = ["80", "443", "8080"]
  }

  # Monitoring UI ports: always open at the firewall level.
  # When auth is disabled, services listen on 0.0.0.0 and are directly accessible.
  # When auth is enabled, services bind to 127.0.0.1 (unreachable from outside)
  # and nginx listens on these same ports with basic auth.
  # 3000 used by Grafana dashboard
  # prometheus_port (default 9090) used by Prometheus web UI
  # 9093 used by AlertManager web UI
  # 16686 used by Jaeger web UI for tracing visualization
  # 19999 used by Netdata monitoring dashboard
  allow {
    protocol = "tcp"
    ports    = ["3000", "${var.prometheus_port}", "9093", "16686", "19999"]
  }

  # Anybody can contact the machine on the open ports.
  source_ranges = ["0.0.0.0/0"]
}

data "google_compute_image" "cos" {
  family  = "cos-stable"
  project = "cos-cloud"
}

data "google_compute_image" "debian" {
  family  = "debian-12"
  project = "debian-cloud"
}

# This module creates a blueprint for the VM that will be spawned.
resource "google_compute_instance_template" "default" {

  # To support the `max-run-duration` argument
  provider = google-beta

  project = var.project_id

  name_prefix = "${terraform.workspace}-template"

  service_account {
    # Google recommends custom service accounts that have cloud-platform scope and permissions granted via IAM Roles.
    email  = google_service_account.default.email
    scopes = ["cloud-platform"]
  }

  # Cloud-init configuration that runs the docker image when the
  # machine is up (see [local.cloud_init])
  metadata = {
    user-data = local.cloud_init
  }

  # We register the subnetwork configuration
  network_interface {
    subnetwork = google_compute_subnetwork.default.self_link
  }

  machine_type = var.machine_type

  disk {
    source_image = local.os_image_map[var.os]
    type         = "PERSISTENT"
    disk_type    = var.disk_type
    disk_size_gb = var.disk_size_gb
    boot         = true
    auto_delete  = true
  }

  region = var.region


  # Write a scheduling block only if variable "max_rune_duration" is set
  dynamic "scheduling" {
    for_each = var.max_run_duration == null ? [] : [var.max_run_duration]
    content {
      max_run_duration {
        seconds = var.max_run_duration
      }

      instance_termination_action = "DELETE"
    }
  }

  # We don't want to replace the instances if there is just a change in the 'max_run_duration'
  lifecycle {
    ignore_changes = [
      scheduling
    ]
  }
}

# This module deploys a set of VM using the same blueprint
module "umig" {
  source  = "terraform-google-modules/vm/google//modules/umig"
  version = "~> 10.0"

  project_id        = var.project_id
  num_instances     = var.number_of_vms
  hostname          = terraform.workspace
  instance_template = google_compute_instance_template.default.self_link
  zones             = [var.zone]
  region            = var.region
  subnetwork        = google_compute_subnetwork.default.self_link

  # This enables to set external IP address for each of the deployed
  # VM
  access_config = [
    for addr in google_compute_address.default[*] : [{
      nat_ip       = addr.address
      network_tier = addr.network_tier
    }]
  ]
}

# This variable outputs the list of IP addressed for each VM deployed
output "addresses" {
  description = "Instances addresses"
  value       = [for instance in google_compute_address.default[*] : instance.address]
}

output "zone" {
  description = "Zone where the VM is deployed"
  value       = var.zone
}

output "machine_type" {
  description = "Machine type"
  # All the instances have the same machine type
  value = length(module.umig.instances_details) > 0 ? module.umig.instances_details[0].machine_type : null
}
