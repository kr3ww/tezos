#!/bin/sh
set -eu

### Create a GitLab package with raw binaries and tarballs

## Testing
# In the GitLab namespace 'nomadic-labs', if you want to iterate using the same tag
# you should manually delete any previously created package, otherwise it will
# reupload the files inside the same package, creating duplicates

# expected env vars
# - architectures
# - GPG_DUAL_SIGNING
# - GPG_KEY_ID
# - GPG_KEY_ID_BIS
# - GPG_PASSPHRASE
# - GPG_PASSPHRASE_BIS
# - GPG_PUBLIC_KEY
# - GCP_LINUX_PACKAGES_BUCKET

# shellcheck source=./scripts/releases/octez-release.sh
. ./scripts/releases/octez-release.sh

# Checks if running in dry-mode
for arg in "$@"; do
  case $arg in
  "--dry-run")
    dry_run="--dry-run"
    echo "Running in dry-run mode. Nothing will be uploaded."
    ;;
  esac
done

# https://docs.gitlab.com/ee/user/packages/generic_packages/index.html#download-package-file
# :gitlab_api_url/projects/:id/packages/generic/:package_name/:package_version/:file_name
gitlab_octez_package_url="${CI_API_V4_URL}/projects/${CI_PROJECT_ID}/packages/generic/${gitlab_octez_binaries_package_name}/${gitlab_package_version}"

gitlab_octez_source_package_url="${CI_API_V4_URL}/projects/${CI_PROJECT_ID}/packages/generic/${gitlab_octez_source_package_name}/${gitlab_package_version}"

gitlab_upload() {
  local_path="${1}"
  remote_file="${2}"
  url="${3-${gitlab_octez_package_url}}"

  # Upload only if not running in dry-run
  if [ -z "${dry_run:-}" ]; then

    echo "Upload to ${url}/${remote_file}"

    i=0
    max_attempts=10

    # Retry because gitlab.com is flaky sometimes, curl upload fails with http status code 524 (timeout)
    while [ "${i}" != "${max_attempts}" ]; do
      i=$((i + 1))
      http_code=$(curl -fsSL -o /dev/null -w "%{http_code}" \
        -H "JOB-TOKEN: ${CI_JOB_TOKEN}" \
        -T "${local_path}" \
        "${url}/${remote_file}")

      # Success
      [ "${http_code}" = '201' ] && return
      # Failure
      echo "Error: HTTP response code ${http_code}, expected 201"
      # Do not backoff after last attempt
      [ "${i}" = "${max_attempts}" ] && break
      # Backoff
      echo "Retry (${i}) in one minute..."
      sleep 60s
    done

    echo "Error: maximum attempts exhausted (${max_attempts})"
    exit 1
  else
    echo "The following file would be uploaded if not running in dry-run mode: ${url}/${remote_file}"
  fi
}

# Retrieve and import GPG keys (keyring is ready after this)
. scripts/ci/repository-keys.sh

# Create the repository root directory and copy the public key
mkdir -p public
echo "$GPG_PUBLIC_KEY" > "public/octez.asc"

# If it's a protected branch the value of $BUCKET will
# be set accordingly by the CI.
BUCKET="$GCP_LINUX_PACKAGES_BUCKET"

./scripts/ci/gcp_auth.sh
GOOGLE_OAUTH_ACCESS_TOKEN=$(gcloud auth print-access-token)
export GOOGLE_OAUTH_ACCESS_TOKEN

echo "Push to $BUCKET"
# Upload only if not running in dry-run
if [ -z "${dry_run:-}" ]; then
  gsutil -m cp -r public/octez.asc gs://"${BUCKET}"
fi

# Loop over architectures
for architecture in ${architectures}; do
  echo "Upload raw binaries (${architecture})"

  # Loop over binaries
  for binary in ${binaries}; do
    gitlab_upload "octez-binaries/${architecture}/${binary}" "${architecture}-${binary}"

    # GPG Signature
    echo "Signing binary file: octez-binaries/${architecture}/${binary}"
    echo "Using key: $GPG_KEY_ID"
    echo "Output: octez-binaries/${architecture}/${binary}.sig"
    echo "$GPG_PASSPHRASE" |
      gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
        -u "$GPG_KEY_ID" \
        -o "octez-binaries/${architecture}/${binary}.sig" \
        --detach-sign "octez-binaries/${architecture}/${binary}"

    # GPG dual signing
    echo "GPG dual signing: $GPG_DUAL_SIGNING"
    if [ "$GPG_DUAL_SIGNING" = "true" ]; then
      echo "Signing binary file: octez-binaries/${architecture}/${binary}"
      echo "Using key: $GPG_KEY_ID_BIS"
      echo "Output: octez-binaries/${architecture}/${binary}.sig.bis"
      echo "$GPG_PASSPHRASE_BIS" |
        gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
          -u "$GPG_KEY_ID_BIS" \
          -o "octez-binaries/${architecture}/${binary}.sig.bis" \
          --detach-sign "octez-binaries/${architecture}/${binary}"

      echo "Appending octez-binaries/${architecture}/${binary}.sig.bis to octez-binaries/${architecture}/${binary}.sig"
      cat "octez-binaries/${architecture}/${binary}.sig.bis" \
        >> "octez-binaries/${architecture}/${binary}.sig"
      rm "octez-binaries/${architecture}/${binary}.sig.bis"
    fi

    # Verify GPG signatures against the exported public key
    scripts/ci/verify_gpg_signature.sh "octez-binaries/${architecture}/${binary}.sig" "octez-binaries/${architecture}/${binary}" "public/octez.asc" "Octez-binary signature"

    gitlab_upload "octez-binaries/${architecture}/${binary}.sig" "${architecture}-${binary}.sig"

  done

  echo "Upload tarball with all binaries (${architecture})"

  mkdir -pv "octez-binaries/octez-${architecture}"
  cp -a octez-binaries/"${architecture}"/* "octez-binaries/octez-${architecture}/"

  cd octez-binaries/
  tar -czf "octez-${architecture}.tar.gz" "octez-${architecture}/"
  gitlab_upload "octez-${architecture}.tar.gz" "${gitlab_octez_binaries_package_name}-linux-${architecture}.tar.gz"

  # GPG Signature
  echo "Signing tar file: octez-${architecture}.tar.gz"
  echo "Using key: $GPG_KEY_ID"
  echo "Output: octez-${architecture}.tar.gz.sig"
  echo "$GPG_PASSPHRASE" |
    gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
      -u "$GPG_KEY_ID" \
      -o "octez-${architecture}.tar.gz.sig" \
      --detach-sign "octez-${architecture}.tar.gz"

  # GPG dual signing
  echo "GPG dual signing: $GPG_DUAL_SIGNING"
  if [ "$GPG_DUAL_SIGNING" = "true" ]; then
    echo "Signing tar file: octez-${architecture}.tar.gz"
    echo "Using key: $GPG_KEY_ID_BIS"
    echo "Output: octez-${architecture}.tar.gz.sig.bis"
    echo "$GPG_PASSPHRASE_BIS" |
      gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
        -u "$GPG_KEY_ID_BIS" \
        -o "octez-${architecture}.tar.gz.sig.bis" \
        --detach-sign "octez-${architecture}.tar.gz"

    echo "Appending octez-${architecture}.tar.gz.sig.bis to octez-${architecture}.tar.gz.sig"
    cat "octez-${architecture}.tar.gz.sig.bis" \
      >> "octez-${architecture}.tar.gz.sig"
    rm "octez-${architecture}.tar.gz.sig.bis"
  fi

  # Verify GPG signatures against the exported public key
  ../scripts/ci/verify_gpg_signature.sh "octez-${architecture}.tar.gz.sig" "octez-${architecture}.tar.gz" "../public/octez.asc" "Octez-tarball signature"

  gitlab_upload "octez-${architecture}.tar.gz.sig" "${gitlab_octez_binaries_package_name}-linux-${architecture}.tar.gz.sig"

  cd ..
done

# Source code archives automatically published in a GitLab release do not have a static checksum,
# which is mandatory for the opam repository, because they are dynamically generated
# => create and upload manually
echo 'Upload tarball of source code and its checksums'

source_tarball="${gitlab_octez_source_package_name}.tar.bz2"

# We are using the export-subst feature of git configured in .gitattributes, requires git version >= 2.35
# https://git-scm.com/docs/git-archive
# https://git-scm.com/docs/gitattributes#_creating_an_archive
git --version
# Verify the placeholder %(describe:tags) is available
git describe --tags

# shellcheck source=./scripts/ci/create_octez_tarball.sh
./scripts/ci/create_octez_tarball.sh

# Verify git expanded placeholders in archive
tar -Oxf "${source_tarball}" "${gitlab_octez_source_package_name}/src/lib_version/exe/get_git_info.ml" | grep "let raw_current_version = \"${CI_COMMIT_TAG}\""

# Checksums
sha256sum "${source_tarball}" > "${source_tarball}.sha256"
sha512sum "${source_tarball}" > "${source_tarball}.sha512"

# GPG Signature
echo "Signing tar file: ${source_tarball}"
echo "Using key: $GPG_KEY_ID"
echo "Output: ${source_tarball}.sig"
echo "$GPG_PASSPHRASE" |
  gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
    -u "$GPG_KEY_ID" \
    -o "${source_tarball}.sig" \
    --detach-sign "${source_tarball}"

# GPG dual signing
echo "GPG dual signing: $GPG_DUAL_SIGNING"
if [ "$GPG_DUAL_SIGNING" = "true" ]; then
  echo "Signing tar file: ${source_tarball}"
  echo "Using key: $GPG_KEY_ID_BIS"
  echo "Output: ${source_tarball}.sig.bis"
  echo "$GPG_PASSPHRASE_BIS" |
    gpg --batch --passphrase-fd 0 --pinentry-mode loopback \
      -u "$GPG_KEY_ID_BIS" \
      -o "${source_tarball}.sig.bis" \
      --detach-sign "${source_tarball}"

  echo "Appending ${source_tarball}.sig.bis to ${source_tarball}.sig"
  cat "${source_tarball}.sig.bis" \
    >> "${source_tarball}.sig"
  rm "${source_tarball}.sig.bis"
fi

# Verify GPG signatures against the exported public key
scripts/ci/verify_gpg_signature.sh "${source_tarball}.sig" "${source_tarball}" "public/octez.asc" "Octez-source-tarball signature"

gitlab_upload "${source_tarball}" "${source_tarball}" "${gitlab_octez_source_package_url}"
gitlab_upload "${source_tarball}.sha256" "${source_tarball}.sha256" "${gitlab_octez_source_package_url}"
gitlab_upload "${source_tarball}.sha512" "${source_tarball}.sha512" "${gitlab_octez_source_package_url}"
gitlab_upload "${source_tarball}.sig" "${source_tarball}.sig" "${gitlab_octez_source_package_url}"
