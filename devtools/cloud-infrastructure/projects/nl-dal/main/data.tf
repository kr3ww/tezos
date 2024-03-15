data "terraform_remote_state" "preparation_state" {
  backend = "gcs"

  config = {
    bucket = var.preparation_state_bucket
    prefix = var.preparation_state_prefix
  }
}
