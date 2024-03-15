locals {
  /* instance */
  machine_type = var.machine_type
  labels = {
    terraform = "true"
  }
  metadata = {
    terraform           = "true"
    project_url         = var.project_url
    docker_registry_url = var.docker_registry_url
  }
  # Startup_script (max 256 kB)
  startup_script = templatefile(
    "./scripts/startup_script.sh", {
      docker_registry_url = var.docker_registry_url
    }
  )

  /* network */
  named_ports = [
    {
      name = "ssh"
      port = "22"
    },
    {
      name = "ssh"
      port = "30000"
    }
  ]

  # image
  source_image         = "cos-stable"
  source_image_family  = ""
  source_image_project = "cos-cloud"

  # Filter to get the latest image built

  /* disks */
  disk_size_gb     = "100"
  disk_type        = "pd-ssd"
  auto_delete      = "true"
  additional_disks = []
}
