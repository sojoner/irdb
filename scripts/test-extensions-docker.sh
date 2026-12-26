#!/bin/bash
set -e

# Simple extension test using Docker
# Usage: ./scripts/test-extensions-docker.sh [image_name] [container_name]

IMAGE_NAME="${1:-sojoner/database:latest}"
CONTAINER_NAME="${2:-irdb-test-$$}"
DB_PASSWORD="test"

echo "🐳 Testing extensions in Docker"
echo "  Image: $IMAGE_NAME"
echo "  Container: $CONTAINER_NAME"
echo ""

# Start container
echo "▶ Starting container..."
docker run -d \
  --name "$CONTAINER_NAME" \
  -e POSTGRES_PASSWORD="$DB_PASSWORD" \
  "$IMAGE_NAME" > /dev/null

# Wait for PostgreSQL to be ready. Over TCP, because the temporary server that
# runs the init scripts only listens on the socket.
echo "⏳ Waiting for PostgreSQL..."
for i in {1..30}; do
  if docker exec "$CONTAINER_NAME" pg_isready -h 127.0.0.1 -U postgres &>/dev/null; then
    echo "✓ PostgreSQL ready"
    break
  fi
  if [ $i -eq 30 ]; then
    echo "✗ PostgreSQL failed to start"
    docker logs "$CONTAINER_NAME" | tail -20
    docker rm -f "$CONTAINER_NAME" > /dev/null
    exit 1
  fi
  sleep 1
done

echo ""

# Run extension test
echo "▶ Running extension tests..."
if docker exec -i "$CONTAINER_NAME" \
  psql -v ON_ERROR_STOP=1 -U postgres -d postgres \
  -f /dev/stdin < tests/sql/test_extensions.sql; then
  echo ""
  echo "✓ All extensions working!"
  RESULT=0
else
  echo ""
  echo "✗ Extension test failed"
  RESULT=1
fi

# Cleanup
echo ""
echo "🧹 Cleaning up container..."
docker rm -f "$CONTAINER_NAME" > /dev/null

exit $RESULT
