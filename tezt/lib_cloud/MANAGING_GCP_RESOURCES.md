# Managing GCP Resources for tezt-cloud

This guide covers how to check whether GCP resources are still allocated,
how to destroy them when the `CLOUD terraform destroy` scenario fails,
and how to monitor costs.

## 1. Checking whether resources are still allocated

### Via `gcloud` CLI (quickest)

List running VMs whose name matches your `TEZT_CLOUD` prefix:

```bash
gcloud compute instances list --filter="status=RUNNING AND name:$TEZT_CLOUD"
```

For a more detailed inventory (instance groups, firewalls, subnets,
addresses, disks, service accounts):

```bash
gcloud compute instances list --filter="name=$TEZT_CLOUD" --format=json
gcloud compute instance-groups list --filter="name=$TEZT_CLOUD" --format=json
gcloud compute addresses list --filter="name=$TEZT_CLOUD" --format=json
gcloud compute firewall-rules list --filter="name=$TEZT_CLOUD" --format=json
gcloud compute networks subnets list --filter="name=$TEZT_CLOUD" --format=json
gcloud compute networks list --filter="name=$TEZT_CLOUD" --format=json
gcloud compute disks list --filter="name=$TEZT_CLOUD" --format=json
gcloud iam service-accounts list --filter="name=$TEZT_CLOUD" --format=json
```

### Via Terraform state

Check Terraform workspaces and their state directly:

```bash
cd tezt/lib_cloud/terraform/vm
terraform workspace list
```

Workspaces matching your namespace are named `$TEZT_CLOUD-0`,
`$TEZT_CLOUD-1`, ..., and `$TEZT_CLOUD-proxy` for the proxy VM. Inspect
resources in a specific workspace:

```bash
terraform workspace select $TEZT_CLOUD-0
terraform state list
terraform show
```

The Terraform state is stored remotely in the GCS bucket `dal-tfstate`,
so this works from any machine with proper credentials.

## 2. Destroying resources

### Option A: via tezt-cloud (recommended first attempt)

```bash
export TEZT_CLOUD=<your-namespace>
dune exec tezt/tests/cloud/main.exe -- CLOUD terraform destroy -v
```

This iterates over all Terraform workspaces prefixed with `$TEZT_CLOUD-`,
runs `terraform destroy --auto-approve` on each, then deletes the
workspaces.

### Option B: via Terraform directly

If the tezt-cloud `DESTROY` scenario fails, do it manually:

```bash
cd tezt/lib_cloud/terraform/vm

# List workspaces to find yours
terraform workspace list

# For each workspace (e.g. yourname-0, yourname-proxy):
terraform workspace select yourname-0
terraform refresh \
  -var="project_id=$(gcloud config get-value project)" \
  -var="machine_type=n1-standard-2" \
  -var="disk_type=pd-standard" \
  -var="disk_size_gb=50"
terraform destroy --auto-approve \
  -var="project_id=$(gcloud config get-value project)" \
  -var="machine_type=n1-standard-2" \
  -var="disk_type=pd-standard" \
  -var="disk_size_gb=50"
```

The `machine_type`, `disk_type`, and `disk_size_gb` variables are
required by the Terraform config. If you don't know the exact values, the
defaults above should work — Terraform reads actual state from the
backend and destroys whatever exists. Repeat for each workspace
(`yourname-0`, `yourname-1`, `yourname-proxy`, etc.).

After destroying all resources, clean up the workspaces:

```bash
terraform workspace select default
terraform workspace delete yourname-0
terraform workspace delete yourname-proxy
```

### Option C: via `gcloud` directly (nuclear option)

If Terraform state is corrupted or out of sync, delete GCP resources
directly. **Important ordering**: delete VMs first, then instance groups,
then firewall rules, then addresses, then subnets, then networks. VMs
hold references to the other resources.

```bash
# Delete VMs
gcloud compute instances list \
  --filter="name:$TEZT_CLOUD" --format="value(name,zone)" | \
  while read name zone; do
    gcloud compute instances delete "$name" --zone="$zone" --quiet
  done

# Delete instance groups
gcloud compute instance-groups unmanaged list \
  --filter="name:$TEZT_CLOUD" --format="value(name,zone)" | \
  while read name zone; do
    gcloud compute instance-groups unmanaged delete "$name" \
      --zone="$zone" --quiet
  done

# Delete firewall rules
gcloud compute firewall-rules list \
  --filter="name:$TEZT_CLOUD" --format="value(name)" | \
  xargs -I{} gcloud compute firewall-rules delete {} --quiet

# Delete static addresses
gcloud compute addresses list \
  --filter="name:$TEZT_CLOUD" --format="value(name,region)" | \
  while read name region; do
    gcloud compute addresses delete "$name" --region="$region" --quiet
  done

# Delete subnets
gcloud compute networks subnets list \
  --filter="name:$TEZT_CLOUD" --format="value(name,region)" | \
  while read name region; do
    gcloud compute networks subnets delete "$name" \
      --region="$region" --quiet
  done

# Delete VPC networks
gcloud compute networks list \
  --filter="name:$TEZT_CLOUD" --format="value(name)" | \
  xargs -I{} gcloud compute networks delete {} --quiet

# Delete disks
gcloud compute disks list \
  --filter="name:$TEZT_CLOUD" --format="value(name,zone)" | \
  while read name zone; do
    gcloud compute disks delete "$name" --zone="$zone" --quiet
  done

# Delete service accounts
gcloud iam service-accounts list \
  --filter="displayName:$TEZT_CLOUD" --format="value(email)" | \
  xargs -I{} gcloud iam service-accounts delete {} --quiet
```

After this, Terraform state will be out of sync. Clean up the workspaces
by selecting each one, running `terraform refresh` to let it detect the
resources are gone, then deleting the workspace.

## 3. Checking costs

### GCP Billing Reports (web console)

Go to **Billing > Reports** in the
[GCP Console](https://console.cloud.google.com/billing):

- **Group by**: "SKU" or "Service" (to see Compute Engine costs)
- **Filter by label or project**: select your project
- **Time range**: set a custom range covering your experiment dates
- Reports can take up to 24h to reflect recent usage

### Cost estimation from resource usage

For a quick estimate without waiting for billing data, check what's
running and estimate manually:

```bash
gcloud compute instances list \
  --filter="status=RUNNING AND name:$TEZT_CLOUD" \
  --format="table(name, zone, machineType.basename(), status, creationTimestamp)"
```

Then cross-reference with
[GCP pricing](https://cloud.google.com/compute/vm-instance-pricing). For
`europe-west1`, an `n1-standard-2` costs roughly $0.095/hour. The
[GCP Pricing Calculator](https://cloud.google.com/products/calculator)
can also help.

### Budget alerts (proactive)

Set up budget alerts to get notified before costs spiral. Via the web
console: **Billing > Budgets & alerts > Create Budget**. Or via gcloud
(requires billing admin):

```bash
gcloud billing budgets create --billing-account=ACCOUNT_ID \
  --display-name="tezt-cloud budget" \
  --budget-amount=100 \
  --threshold-rule=percent=0.5 \
  --threshold-rule=percent=0.9 \
  --threshold-rule=percent=1.0
```

## Quick reference

| Task | Command |
|------|---------|
| Check running VMs | `gcloud compute instances list --filter="status=RUNNING AND name:$TEZT_CLOUD"` |
| Destroy (preferred) | `dune exec tezt/tests/cloud/main.exe -- CLOUD terraform destroy -v` |
| Destroy (terraform) | `cd tezt/lib_cloud/terraform/vm && terraform workspace select <ws> && terraform destroy --auto-approve -var=...` |
| Destroy (gcloud) | `gcloud compute instances delete <name> --zone=<zone> --quiet` (+ other resource types) |
| Estimate costs | `gcloud compute instances list --filter="status=RUNNING AND name:$TEZT_CLOUD" --format="table(name,machineType.basename(),creationTimestamp)"` |
