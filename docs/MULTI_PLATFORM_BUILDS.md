# Multi-Platform Docker Builds

This guide explains how to build `sojoner/database` for both ARM64 (macOS) and AMD64 (Linux/Intel) architectures.

## Quick Start

### Local Development (Single Platform)
For testing on your current machine:

```bash
make compose-build
docker-compose up
```

### Multi-Platform Build (Push to Registry)

#### 1. Setup buildx builder (one-time)
```bash
make compose-build-setup
```

#### 2. Configure registry credentials
```bash
# For Docker Hub
docker login

# For other registries
docker login your-registry.com
```

#### 3. Build and push multi-platform image
```bash
make compose-build-multi
```

## Architecture Support

The Dockerfile is optimized for:
- **linux/amd64** - Intel/AMD processors (Linux servers)
- **linux/arm64** - ARM processors (Apple Silicon Macs, ARM servers)

## How It Works

### Builder Stage
Uses `--platform=$BUILDPLATFORM` to ensure the Rust compiler runs on the native build machine. This is essential for building complex extensions like ParadeDB pg_search.

### Runtime Stage
Automatically targets the correct platform. The COPY instructions for built extensions work seamlessly across architectures.

## Manual Build Commands

### Local Build (Current Platform)
```bash
docker buildx build --load -t sojoner/database:latest .
```

### Multi-Platform Build (Requires Registry)
```bash
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -t sojoner/database:0.0.8 \
  -t sojoner/database:latest \
  --push .
```

## Troubleshooting

### Error: "failed to load cache..."
- Clear buildx cache: `docker buildx prune`
- Rebuild: `make compose-build-setup && make compose-build-multi`

### Extensions missing on ARM64
- Verify builder stage completes: Check `docker buildx du`
- Check extension files in COPY commands (Dockerfile lines 78-84)

### Push fails with 401 Unauthorized
- Verify credentials: `docker login your-registry.com`
- Check image name matches your registry

## Notes

- Multi-platform builds require pushing to a registry (cannot use `--load` with multiple platforms)
- Build time is ~2x longer due to compiling for both architectures
- Cache is maintained per-platform automatically by buildx
