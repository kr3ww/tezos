# Octez E2E Docker Tests (packages + static binaries)

Services: `debian`, `rocky`, `static` (all run systemd).

## Build
```bash
cd docker-e2e
docker compose build
```

## Debian/Ubuntu packages
```bash
docker compose up -d debian
docker exec -it $(docker compose ps -q debian) /opt/run-tests.sh
# Heavy weeklynet snapshot:
docker exec -it $(docker compose ps -q debian) /opt/run-weekly-snapshot.sh
```

## Rocky Linux packages
```bash
docker compose up -d rocky
docker exec -it $(docker compose ps -q rocky) /opt/run-tests.sh
docker exec -it $(docker compose ps -q rocky) /opt/run-weekly-snapshot.sh
```

## Static binaries (GitLab Packages)
```bash
docker compose build   --build-arg OCTEZ_STATIC_URL="https://gitlab.com/tezos/tezos/-/package_files/<FILE_ID>/download"   static
docker compose up -d static
docker exec -it $(docker compose ps -q static) /opt/run-tests.sh
docker exec -it $(docker compose ps -q static) /opt/run-weekly-snapshot.sh
```
