# random string used to identify the deployment
resource "random_string" "rand_id" {
  length  = 4
  special = false
  upper   = false
}

# password generation for Prometheus and Grafana if not given with var.prom_graf_password
resource "random_password" "basic_auth" {
  length      = 40
  min_lower   = 5
  min_numeric = 5
  min_upper   = 5
  special     = false
}

locals {
  experiment_id   = "${var.experiment_name}-${random_string.rand_id.result}"
  user            = var.prom_graf_user
  password        = var.prom_graf_password != "" ? var.prom_graf_password : random_password.basic_auth.result
  password_bcrypt = var.prom_graf_password != "" ? bcrypt(var.prom_graf_password, 14) : bcrypt(random_password.basic_auth.result, 14)
}

### network deployment ###

resource "google_compute_network" "this" {
  name                     = "${local.experiment_id}-vpc"
  auto_create_subnetworks  = false
  enable_ula_internal_ipv6 = true
}

resource "google_compute_subnetwork" "this" {
  name             = "${local.experiment_id}-subnet"
  network          = google_compute_network.this.self_link
  region           = var.region
  ip_cidr_range    = "10.10.0.0/16"
  stack_type       = "IPV4_IPV6"
  ipv6_access_type = "EXTERNAL"
}

resource "google_compute_firewall" "this" {
  name    = "${local.experiment_id}-firewall"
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
    ports    = ["8080"] # For monitoring purpose: cAdvisor
  }
  allow {
    protocol = "tcp"
    ports    = ["19999"] # For monitoring purpose: netdata
  }
  allow {
    protocol = "tcp"
    ports    = ["22", "30000"] # default ssh + container
  }
  allow {
    protocol = "tcp"
    ports    = ["${var.base_port}-${var.base_port + var.ports_per_machine}"]
  }
  source_ranges = ["0.0.0.0/0"] # Allow incoming traffic from all IPv4 source addresses to the specified open ports.
  # source_tags   = []
  # target_tags   = []
}

### service account for all the deployed machines

resource "google_service_account" "this" {
  account_id   = local.experiment_id
  display_name = local.experiment_id
  description  = "Terraform generated service account"
}

# access to the docker registry
resource "google_project_iam_member" "artifactregistry_reader" {
  project = var.project_id
  role    = "roles/artifactregistry.reader"
  member  = "serviceAccount:${google_service_account.this.email}"
}

# access to compute
resource "google_project_iam_member" "compute_viewer" {
  project = var.project_id
  role    = "roles/compute.viewer"
  member  = "serviceAccount:${google_service_account.this.email}"
}

### monitoring machine ###

resource "google_compute_address" "this" {
  name         = "monitoring-ip"
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
  region       = var.region
}

resource "google_compute_instance" "vm-monitoring" {
  project      = var.project_id
  name         = "${local.experiment_id}-monitoring"
  machine_type = "n1-standard-1"
  zone         = var.zone
  boot_disk {
    initialize_params {
      image = "cos-cloud/cos-101-lts"
    }
  }
  network_interface {
    subnetwork_project = google_compute_subnetwork.this.project
    subnetwork         = google_compute_subnetwork.this.self_link
    access_config {
      nat_ip = google_compute_address.this.address
    }
  }
  tags = []
  metadata = {
    terraform                 = "true"
    startup-script            = file("./scripts/startup_script.sh")
    install-docker-compose-sh = file("./scripts/install-docker-compose.sh")
    docker-compose-yml = templatefile("./templates/docker-compose.yml", {
      config_folder = "/home/dockeruser"
    })
    prometheus-yml = templatefile("./templates/prometheus.yml", {
      basic_auth_user     = local.user
      basic_auth_password = local.password
      self_instance_name  = "${local.experiment_id}-monitoring"
      project             = var.project_id
      zones               = var.monitored_zones
    })
    grafana-ini = templatefile("./templates/grafana.ini", {
      grafana_instance_name  = "${local.experiment_id}-monitoring"
      grafana_admin_user     = local.user
      grafana_admin_password = local.password
    })
    datasources-yml = templatefile("./templates/datasources.yml", {
      basic_auth_user     = local.user
      basic_auth_password = local.password
    })
    google-logging-enabled    = "true"
    google-monitoring-enabled = "true"
  }
  labels = {
    terraform = "true"
  }
  service_account {
    email  = google_service_account.this.email
    scopes = ["cloud-platform"]
  }

  depends_on = [
    google_service_account.this,
    google_project_iam_member.artifactregistry_reader,
    google_project_iam_member.compute_viewer
  ]
}
