"""Dagger module for Octez CI packaging.

Builds .deb and .rpm packages for multiple distributions in parallel.
Maps to: ci/lib_tezos_ci_jobs/debian_repository.ml + rpm_repository.ml
Phase: 2d

PRODUCTION GAP: In production, packaging uses dpkg-buildpackage and rpmbuild
with full Debian control files (debian/control, debian/rules, debian/changelog),
RPM spec files per binary, systemd service files, man pages, and GPG-signed
repositories. This staging module uses fpm for simplified single-binary
packaging to demonstrate the Dagger parallelism pattern.
"""

from .main import Package as Package
