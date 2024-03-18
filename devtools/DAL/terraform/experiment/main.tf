resource "google_compute_address" "this" {
  count        = var.number_of_machines
  name         = format("address-%s-%s-%02d", data.terraform_remote_state.preparation_state.outputs.experiment_id, var.hostname, count.index + 1)
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
  region       = var.region
}

resource "google_compute_address" "internal" {
  count        = var.number_of_machines
  name         = format("internal-address-%s-%s-%02d", data.terraform_remote_state.preparation_state.outputs.experiment_id, var.hostname, count.index + 1)
  address_type = "INTERNAL"
  subnetwork   = data.terraform_remote_state.preparation_state.outputs.subnet_self_link
  region       = var.region
}

module "vm_instance_template" {
  source  = "terraform-google-modules/vm/google//modules/instance_template"
  version = "~> 11.0.0"

  project_id   = var.project_id
  name_prefix  = "${data.terraform_remote_state.preparation_state.outputs.experiment_id}-${var.hostname}"
  machine_type = var.machine_type
  labels = {
    terraform = "true"
  }
  tags = []
  metadata = {
    terraform = "true"
    startup-script = templatefile("./scripts/startup_script.sh", {
      config_folder              = "/home/dockeruser"
      docker_registry_url_parent = var.docker_registry_url
      docker_registry_url        = "${var.docker_registry_url}/${var.project_id}/${var.docker_registry_name}"
      dal_image     = "${var.docker_registry_url}/${var.project_id}/${var.docker_registry_name}/${var.dal_image_name}"
      dal_port      = 30000
    })
    install-docker-compose-sh = file("./scripts/install-docker-compose.sh")
    docker-compose-yml = templatefile("./templates/docker-compose.yml", {
      config_folder = "/home/dockeruser"
      dal_image     = "${var.docker_registry_url}/${var.project_id}/${var.docker_registry_name}/${var.dal_image_name}"
      dal_port      = 30000
    })
  }
  service_account = {
    email  = data.terraform_remote_state.preparation_state.outputs.service_account_email
    scopes = ["cloud-platform"]
  }

  /* network */
  subnetwork         = data.terraform_remote_state.preparation_state.outputs.subnet_self_link
  subnetwork_project = var.project_id
  can_ip_forward     = "false"

  /* image */
  source_image         = "cos-stable"
  source_image_project = "cos-cloud"

  /* disks */
  disk_size_gb     = "100"
  disk_type        = "pd-ssd"
  auto_delete      = "true"
  additional_disks = []
}

module "vm_umig" {
  source             = "terraform-google-modules/vm/google//modules/umig"
  version            = "~> 10.0"
  project_id         = var.project_id
  subnetwork         = data.terraform_remote_state.preparation_state.outputs.subnet_self_link
  subnetwork_project = var.project_id
  hostname           = "${data.terraform_remote_state.preparation_state.outputs.experiment_id}-${var.hostname}"
  static_ips         = google_compute_address.internal[*].address
  num_instances      = var.number_of_machines
  instance_template  = module.vm_instance_template.self_link
  named_ports = [
    {
      name = "ssh"
      port = "22"
    },
    {
      name = "ssh"
      port = var.base_port
    }
  ]
  region = var.region
  access_config = [
    for addr in google_compute_address.this[*] : [{
      nat_ip       = addr.address
      network_tier = "PREMIUM"
    }]
  ]
}
