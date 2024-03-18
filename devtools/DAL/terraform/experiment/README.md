# Deploy to Google Cloud VM

Terraform for deploying docker images to the Google Cloud VM.

It will run `num_instances` (see the "Variables" section below) number of VM instances with machine type `machine_type` under the host name `hostname`. Each VM instance will run the docker image created in `../prerequisite/docker/`.

## Variables

| Name                     | Description                                                                                                                              | Type     | Default                     | Required |
|--------------------------|------------------------------------------------------------------------------------------------------------------------------------------|----------|-----------------------------|:--------:|
| project_id               | The GCP project ID.                                                                                                                      | `string` | "nl-dal"                    |   yes    |
| preparation_state_bucket | The bucket storing the terraform state of the preparation deployment                                                                     | `string` | None                        |   yes    |
| preparation_state_prefix | The path in the bucket storing the terraform state of the preparation deployment                                                         | `string` | "preparation-state"         |   yes    |
| region                   | The GCP region.                                                                                                                          | `string` | "europe-west1"              |   yes    |
| zone                     | The zone within the region.                                                                                                              | `string` | "europe-west1-c"            |   yes    |
| hostname                 | Hostname prefix for instances. Using different hostnames ensures that resources remain distinct and non-conflicting for each experiment. | `string` | None                        |   yes    |
| machine_type             | Machine type of the VM instance.                                                                                                         | `string` | "c2-standard-4"             |   yes    |
| number_of_machines       | The number of VM instances to run.                                                                                                       | `string` | "1"                         |   yes    |
| docker_registry_url      | Google docker image registry (artifact registry) URL to authenticate with                                                                | `string` | europe-west1-docker.pkg.dev |   yes    |
| docker_registry_name     | The docker registry                                                                                                                      | `string` | docker-registry             |   yes    |
| dal_image_name           | Name of the DAL image (format: 'image:version')                                                                                          | `string` | saroupille:latest           |   yes    |
| base_port                | First open port by the firewall                                                                                                          | `number` | 30000                       |   yes    |

## Prerequisite

### Create a Google Cloud Storage bucket for storing your terraform state

Follow `../state-bucket/README.md`.

### Start the Preparation deployment

Follow `../Preparation/README.md`.

## How to Deploy

First, initialize terraform using the bucket you created in the previous section.

```shell
terraform init
```

Run terraform plan and check the execution plan. You can use any string as `<hostname>`. However, to avoid conflicts with others, it's advisable to use a unique identifier such as your `<name>`.

```shell
terraform plan --var hostname="<hostname>"
```

If the plan looks good, apply the change.

```shell
terraform apply --var hostname="<hostname>"
```

You should see an output that looks like this:

```shell
ssh_addresses = [
  "<ssh-address>",
]
```

## How to Interact with the VM

Since:

- The VM routes `30000` to the docker container.
- The docker container opens `30000` for SSH.

You should be able to interact with the deployed docker image via the address `<ssh-address>` and port `30000` using SSH and/or SCP.

You can SSH into the docker image by running:

```shell
ssh  root@<ssh-address> -p 30000
```

You can push files by running:

```shell
scp -P 30000 <path-to-file> root@<ssh-address>:<file-name>
```

For example, if you want to push your local `octez-node` you can run:

```shell
scp -P 30000 <path-to-your-octez-node> root@<ssh-address>:octez-node
```

## How to Destroy

Do not forget to destroy the deployed VM once you are finished with your testing.

```shell
terraform destroy --var hostname="<hostname>"
```
