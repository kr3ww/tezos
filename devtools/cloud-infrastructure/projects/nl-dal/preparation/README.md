# Deploy to Google Cloud

Terraform for deploying the VPC, subnets.

## Variables

| Name          | Description                                                                                                                              | Type     | Default          | Required |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | -------- | ---------------- | :------: |
| project_url   | GitLab - The HTTPS address of the project                                                                                                | `string` | "[https://gitlab.com/tezos/tezos/](https://gitlab.com/tezos/tezos/)"         |   yes    |
| project_id    | The GCP project ID.                                                                                                                      | `string` | "nl-dal"         |   yes    |
| region        | The GCP region.                                                                                                                          | `string` | "europe-west1"   |   yes    |
| zone          | The zone within the region.                                                                                                              | `string` | "europe-west1-c" |   yes    |

## Prerequisite

### Create a Google Cloud Storage bucket for storing your terraform state

Follow [../prerequisite/state-storage-bucket/README.md](../prerequisite/state-storage-bucket/README.md).

## How to Deploy

First, initialize terraform using the bucket you created in the previous section. This can be done by referencing the `terraform.tfvars` file you created in `../prerequisite/state-storage-bucket/README.md`.

```shell
terraform init -backend-config "bucket=<BUCKET_NAME>" -backend-config "prefix=preparation-state"
```

Run terraform plan and check the execution plan.

```shell
terraform plan
```

If the plan looks good, apply the change.

```shell
terraform apply
```

You should see an output that looks like this:

```shell
Apply complete! Resources: 4 added, 0 changed, 0 destroyed.

Outputs:

network_name = ...
network_self_link = ...
project_id = "nl-dal"
project_url = "https://gitlab.com/tezos/tezos/"
rand_id = ...
region = "europe-west1"
subnet_name = ...
subnet_self_link = ...
```

## How to Destroy

Do not forget to destroy the deployment once you are finished with your testing.

```shell
terraform destroy
```
