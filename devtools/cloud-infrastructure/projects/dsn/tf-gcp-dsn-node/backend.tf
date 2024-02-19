terraform {
  backend "gcs" {
    bucket = "dsn-benchmark-tfstate"
    prefix = "terraform/julien/state/dsn-node"
  }
}
