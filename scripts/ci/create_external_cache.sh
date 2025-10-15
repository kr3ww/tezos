#!/bin/sh

echo "coucou"

if [ -d "/cache-external" ] && [ -d "/builds" ]; then
  echo "Setting up external cache symlink..."
  mkdir -p /builds/tezos/tezos
  ln -sf /cache-external /builds/tezos/tezos/.cache_external
  echo "External cache symlink created: /builds/tezos/tezos/.cache_external -> /cache-external"
fi
