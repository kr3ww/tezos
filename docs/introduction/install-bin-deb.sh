#!/bin/sh

distribution=$1
release=$2
rc=$3

if [ "$rc" = "rc" ]; then
  distribution="RC/$distribution"
fi

set -e
set -x

# [install prerequisites]
apt update
apt install -y sudo gpg curl
# [add repository]
REPO="deb [arch=amd64] https://tezos-linux-repo-dev.storage.googleapis.com/$distribution $release main"
curl "https://tezos-linux-repo-dev.storage.googleapis.com/$distribution/octez.asc" | sudo gpg --dearmor -o /etc/apt/trusted.gpg.d/octez.gpg
echo "$REPO" > /etc/apt/sources.list.d/octez.list
apt-get update

# [install tezos]
sudo apt install -y octez-client
sudo apt install -y octez-node
sudo apt install -y octez-baker

# [test executables]
octez-client --version
octez-node --version
octez-baker-Proxford --version
octez-accuser-Proxford --version
