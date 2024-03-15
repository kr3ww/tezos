resource "random_string" "rand_id" {
  length  = 8
  special = false
  upper   = false
}

resource "google_compute_network" "this" {
  name                     = "${random_string.rand_id.result}-vpc"
  # name                     = "${var.project_id}-${random_string.rand_id.result}-vpc"
  auto_create_subnetworks  = false
  enable_ula_internal_ipv6 = true
}

resource "google_compute_subnetwork" "this" {
  name             = "${random_string.rand_id.result}-subnet"
  # name             = "${var.project_id}-${random_string.rand_id.result}-subnet"
  network          = google_compute_network.this.self_link
  region           = var.region
  ip_cidr_range    = "10.10.0.0/16"
  stack_type       = "IPV4_IPV6"
  ipv6_access_type = "EXTERNAL"
}

resource "google_compute_firewall" "this" {
  # name    = "${var.project_id}-${random_string.rand_id.result}-firewall"
  name    = "${random_string.rand_id.result}-firewall"
  network = google_compute_network.this.self_link
  allow {
    protocol = "icmp"
  }
  allow {
    protocol = "tcp"
    ports    = ["22", "8732"]
  }
  allow {
    protocol = "tcp"
    ports    = ["3000"] # For monitoring purpose: Grafana
  }
  allow {
    protocol = "tcp"
    ports    = ["9090"] # For monitoring purpose: Prometheus
  }
  allow {
    protocol = "tcp"
    ports    = ["9100"] # For monitoring purpose: node-exporter
  }
  allow {
    protocol = "tcp"
    ports    = ["22", "30000"] # default ssh + container
  }
  allow {
    protocol = "tcp"
    ports    = ["30001-30999"] # Opened for the experiment. Will be routed to the docker container.
  }
  source_ranges = ["0.0.0.0/0"] # Allow incoming traffic from all IPv4 source addresses to the specified open ports.
  # source_tags   = []
  # target_tags   = []
}
