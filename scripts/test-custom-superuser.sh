#!/usr/bin/env bash
# Boot the image with a non-default POSTGRES_USER and verify the init scripts succeed.
# Mounts the repo's init scripts over the image's, so it tests local changes without a rebuild.
set -euo pipefail

IMAGE="${IMAGE:-sojoner/database:0.1.0-amd64}"
SUPERUSER="${TEST_SUPERUSER:-rag_user}"
NAME="${TEST_CONTAINER:-irdb-custom-superuser-test}"
INIT_DIR="$(cd "$(dirname "$0")/.." && pwd)/docker-entrypoint-initdb.d"

docker stop "$NAME" >/dev/null 2>&1 || true
docker run --rm -d --name "$NAME" -e POSTGRES_USER="$SUPERUSER" -e POSTGRES_PASSWORD=test -e POSTGRES_DB=app \
  -v "$INIT_DIR:/docker-entrypoint-initdb.d:ro" "$IMAGE" >/dev/null
trap 'docker stop "$NAME" >/dev/null 2>&1 || true' EXIT

# initdb runs a temporary server first; wait until the final one answers and stays up.
for _ in $(seq 60); do
  sleep 3
  docker ps -q --filter "name=$NAME" | grep -q . || { echo "FAIL: container exited"; docker logs "$NAME" 2>&1 | grep -m3 ERROR || true; exit 1; }
  if docker logs "$NAME" 2>&1 | grep -q "PostgreSQL init process complete"; then
    docker exec "$NAME" psql -U "$SUPERUSER" -d app -Atc "select count(*) from ai_data.documents" >/dev/null
    echo "OK: init scripts pass with POSTGRES_USER=$SUPERUSER"; exit 0
  fi
done
echo "FAIL: timeout"; exit 1
