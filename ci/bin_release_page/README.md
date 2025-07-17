# Octez Release Page

Assets are distributed with both the Octez releases and the individual components of each Octez minor release.
To make these assets easily accessible, release pages can be generated using the `ci/bin_release_page/release_page.ml` script.
This script enables the creation of release pages for any given component, specifying a set of asset types and the storage location where the assets are distributed.

## Usage

Details on the usage are available with:

```shell
release_page --help
```

## Example

```shell
release_page --component rollup-node --title "Rollup Node Releases" --bucket release-page-test.nomadic-labs.com --path releases/ changelog binaries packages
```

Will create a release page titled ``Rollup Node Releases`` for the ``rollup-node`` component.
The page will contain asset sections for each version, read from ``release-page-test.nomadic-labs.com/releases/rollup-node/versions.json``.
The sections will contain:
  - A link to the changelogs.
  - A list of link to download binaries stored in ``release-page-test.nomadic-labs.com/releases/rollup-node/rollup-node-vx.y/binaries/``.
  - A link to the packages install instructions.

The assets and the version file will be retrieved from ``s3://release-page-test.nomadic-labs.com/releases/``

## Storage

Currently, the release page uses S3 buckets for asset storage.

As mentioned in the usage documentation , you should use the ``--bucket BUCKET`` and ``--path PATH`` arguments to specify the bucket and path where the release page assets are stored. BUCKET is the address of the bucket, and PATH is the location within the bucket where the assets are kept.
The ``PATH`` argument is optional; if not provided, the root of the bucket will be used.

The bucket structure should look like this:

```
s3://<BUCKET>/<PATH>/
├── versions.json
├── octez-vX.Y
│   ├── binaries/x86_64/
│   │   ├── sha256sums.txt
│   │   ├── exe1
│   │   ├── ...
│   ├── binaries/arm64/
│   │   ├── sha256sums.txt
│   │   ├── exe1
│   │   ├── ...
│   └── .../
├── ...
├── COMPONENT/
│   ├── versions.json
│   ├── COMPONENT-vX.Y/
│   │   ├── binaries/x86_64/
│   │   │   ├── sha256sums.txt
│   │   │   ├── exe1
│   │   │   ├── ...
│   │   ├── binaries/arm64/
│   │   ├── .../
│   └── .../
```

Each component has its own subdirectory containing a  ``versions.json`` file. This file includes information about the component versions. For version X.Y, there must be a subdirectory ``COMPONENT-vX.Y`` that contains the assets for that version.

Binaries must be accompanied by a ``sha256sums.txt`` file.

For Octez, both the ``versions.json`` file and version-specific folders are located directly under ``<BUCKET>/<PATH>``.

## Assets

There a 3 types of assets that can be represented in the release page:
  - ``changelog``
  - ``packages``
  - ``binaries``

The ``changelog`` will simply be represented by a section with a link to the changelog of the version.

The ``packages`` will be described be a section for each architecture containing a link to the instruction to install or update the packages.

The ``binaries`` will be represented as a list of links to download each binary, along with its associated checksum.
