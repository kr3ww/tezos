#!/bin/sh
set -eu

### Create a GitLab release with links to all the related resources

## Testing
# In the GitLab namespace 'nomadic-labs', if you want to iterate using the same tag
# you should manually delete any previously created release, otherwise it will error

# shellcheck source=./scripts/ci/data-encoding-release.sh
. ./scripts/ci/data-encoding-release.sh

echo "Query GitLab to get generic package URL"

# https://docs.gitlab.com/ee/api/packages.html#within-a-project
# :gitlab_api_url/projects/:id/packages
source_web_path=$(curl -fsSL -X GET \
  -H "JOB-TOKEN: ${CI_JOB_TOKEN}" \
  "${CI_API_V4_URL}/projects/${CI_PROJECT_ID}/packages?sort=desc&package_name=${gitlab_data_encoding_source_package_name}" |
  jq -r ".[] | select(.version==\"${gitlab_package_version}\") | ._links.web_path")

if [ -z "${web_path}" ]; then
  echo "Error: could not find package matching version ${gitlab_package_version}"
  exit 1
else
  gitlab_data_encoding_source_url="https://${CI_SERVER_HOST}${source_web_path}"
fi

if [ -z "${deb_web_path}" ]; then
  echo "Error: could not find debian package matching version ${gitlab_package_version}"
  exit 1
else
  gitlab_deb_packages_url="https://${CI_SERVER_HOST}${deb_web_path}"
fi

if [ -z "${rpm_web_path}" ]; then
  echo "Error: could not find rpm package matching version ${gitlab_package_version}"
  exit 1
else
  gitlab_rpm_packages_url="https://${CI_SERVER_HOST}${rpm_web_path}"
fi

# GitLab Release command-line tool
# https://gitlab.com/gitlab-org/release-cli

# Enable release-cli verbose mode
export DEBUG='true'

release-cli create \
  --name="${gitlab_release_name}" \
  --tag-name="${CI_COMMIT_TAG}" \
  --assets-link="{\"name\":\"Data Encoding source\",\"url\":\"${gitlab_data_encoding_source_url}\",\"link_type\":\"other\"}"
