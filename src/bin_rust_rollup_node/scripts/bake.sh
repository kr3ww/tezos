
ROOTDIR=$(
  if command -v jj >/dev/null 2>&1; then
    jj root
  elif command -v git >/dev/null 2>&1; then
    git rev-parse --show-toplevel
  fi
)

eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`

while octez-client bake for --minimal-timestamp; do sleep 1; done
