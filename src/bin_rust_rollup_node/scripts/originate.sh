# Assumes the environment is populated with the required aliases from prep_sandbox_cmd.sh

ROOTDIR=$(
  if command -v jj >/dev/null 2>&1; then
    jj root
  elif command -v git >/dev/null 2>&1; then
    git rev-parse --show-toplevel
  fi
)

eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`

# Activate alpha protocol & bake it
octez-activate-alpha

octez-client bake for --minimal-timestamp

# Do origination
