Name: octez
Version: %{version}
Release: 1%{?dist}
Summary: Octez blockchain node and client (staging)
License: MIT

%description
Octez staging package containing node and client binaries.
Maps to the production per-binary RPM specs in
scripts/packaging/octez/rpm/SPECS/*.spec.

%install
mkdir -p %{buildroot}/usr/bin/
install -m 0755 %{_sourcedir}/octez-node %{buildroot}/usr/bin/
install -m 0755 %{_sourcedir}/octez-client %{buildroot}/usr/bin/

%files
/usr/bin/octez-node
/usr/bin/octez-client
