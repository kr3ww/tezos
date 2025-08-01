#!/usr/bin/env bash

set -e
set -x

cd "${CI_PROJECT_DIR}" || exit 1

echo "Pushing on staging."
# Install S3 CLI; credentials are set via the AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY environment variables in CI
sudo apk add aws-cli
aws configure set s3.max_concurrent_requests 500
aws configure set s3.max_bandwidth 1GB/s
export AWS_ACCESS_KEY_ID=${AWS_ACCESS_KEY_ID_STAGING}
export AWS_SECRET_ACCESS_KEY=${AWS_SECRET_ACCESS_KEY_STAGING}
# Update S3
# https://awscli.amazonaws.com/v2/documentation/api/latest/reference/s3/sync.html
time aws s3 sync docs/_build/ s3://site-stage.next-octez-tezos-com.tzstaging.com/docs/ --delete --only-show-errors
