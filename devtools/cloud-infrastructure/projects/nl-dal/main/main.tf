resource "google_service_account" "this" {
  account_id   = "terraform-generated-${data.terraform_remote_state.preparation_state.outputs.rand_id}"
  display_name = "terraform-generated-${data.terraform_remote_state.preparation_state.outputs.rand_id}"
  description  = "Terraform generated service account"
}

resource "google_project_iam_member" "this" {
  project = var.project_id
  role    = "roles/artifactregistry.reader"
  member  = "serviceAccount:${google_service_account.this.email}"
}

resource "google_compute_address" "this" {
  count        = var.num_instances
  name         = format("address-%s-%02d", var.hostname, count.index + 1)
  address_type = "EXTERNAL"
  network_tier = "PREMIUM"
  region       = var.region
}

resource "google_compute_address" "internal" {
  count        = var.num_instances
  name         = format("internal-address-%s-%02d", var.hostname, count.index + 1)
  address_type = "INTERNAL"
  subnetwork   = data.terraform_remote_state.preparation_state.outputs.subnet_self_link
  region       = var.region
}

module "vm_instance_template" {
  source  = "terraform-google-modules/vm/google//modules/instance_template"
  version = "~> 7.9.0"

  project_id   = var.project_id
  name_prefix  = "${var.hostname}-instance-template"
  machine_type = local.machine_type
  labels       = local.labels
  tags         = []
  metadata     = local.metadata
  service_account = {
    email  = google_service_account.this.email
    scopes = ["cloud-platform"]
  }
  startup_script = local.startup_script

  /* network */
  network            = ""
  subnetwork         = data.terraform_remote_state.preparation_state.outputs.subnet_self_link
  subnetwork_project = var.project_id
  can_ip_forward     = "false"

  /* image */
  source_image         = local.source_image
  source_image_family  = local.source_image_family
  source_image_project = local.source_image_project

  /* disks */
  disk_size_gb     = local.disk_size_gb
  disk_type        = local.disk_type
  auto_delete      = local.auto_delete
  additional_disks = local.additional_disks
}

module "vm_umig" {
  source             = "terraform-google-modules/vm/google//modules/umig"
  version            = "~> 7.9.0"
  project_id         = var.project_id
  network            = ""
  subnetwork         = data.terraform_remote_state.preparation_state.outputs.subnet_self_link
  subnetwork_project = var.project_id
  hostname           = var.hostname
  static_ips         = google_compute_address.internal[*].address
  num_instances      = var.num_instances
  instance_template  = module.vm_instance_template.self_link
  named_ports        = local.named_ports
  region             = var.region
  access_config = [
    for addr in google_compute_address.this[*] : [{
      nat_ip       = addr.address
      network_tier = "PREMIUM"
    }]
  ]
}
