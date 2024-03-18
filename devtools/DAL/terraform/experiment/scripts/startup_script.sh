#!/bin/bash -xe

config_folder=/home/dockeruser/

# Create a docker user
useradd -m dockeruser -G docker

# Get files
curl -H 'Metadata-Flavor: Google' "http://metadata.google.internal/computeMetadata/v1/instance/attributes/docker-compose-yml" > "${config_folder}"/docker-compose.yml
chown -R dockeruser:dockeruser "${config_folder}"

# Run containers as dockeruser
sudo -u dockeruser bash << EOF

# Docker registry authentication
docker-credential-gcr configure-docker --registries="${docker_registry_url_parent}"
docker-credential-gcr configure-docker --registries="${docker_registry_url}"

# Install docker-compose
curl -s -H 'Metadata-Flavor: Google' "http://metadata.google.internal/computeMetadata/v1/instance/attributes/install-docker-compose-sh" | bash

# Start Containers with docker-compose in container (not available on cos-101-lts)
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock -v "${config_folder}":"${config_folder}" -w="${config_folder}" docker/compose:1.29.2 up -d

# Start DAL image
docker run -d --restart="unless-stopped" --name="dal" -p "${dal_port}":"${dal_port}" "${dal_image}"
EOF
