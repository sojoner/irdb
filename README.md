# IRDB - Learning Hybrid Search in PostgreSQL & Rust

A study project exploring **hybrid search** by combining BM25 full-text search with vector similarity search in PostgreSQL.

## What is This?

This project demonstrates how to combine two complementary search approaches:

- **Lexical search (BM25)** - Keyword matching for brands, models, technical terms
- **Semantic search (Vector)** - Meaning-based similarity for natural language queries
- **Weighted combination** - Blending both methods (30% BM25 + 70% Vector)

## Key Technologies

- **PostgreSQL 19.0** - Latest stable PostgreSQL
- **ParadeDB pg_search 0.28.4** - BM25 full-text search with custom operators
- **Apache AGE 1.8.0** - Graph queries on PostgreSQL
- **pgvector 1.0.0** - Vector similarity search with HNSW indexing
- **pg_major_clust 0.0.4 (alpha)** - Clusters the rows of a query by their embeddings
- **Rust** - Type-safe, data-oriented API layer
- **Leptos 0.7+** - Reactive web framework (in progress)
- **CloudNativePG** - Kubernetes operator for high availability

## Releases & Docker Hub

The database image is published to Docker Hub as `sojoner/database`. Pull the latest release with:

```bash
docker pull sojoner/database:1.1.0-amd64
```

Images are tagged per architecture: on arm64, use `1.1.0-arm64` instead. There is no plain `1.1.0` tag, and `latest` still points to 0.1.3 (PostgreSQL 18).

| Version | Release | Docker Hub tag |
|---------|---------|----------------|
| 1.1.0 (adds pg_major_clust, pg_search 0.28.4) | [Release notes](https://github.com/sojoner/irdb/releases/tag/1.1.0) | [`1.1.0-amd64`, `1.1.0-arm64`](https://hub.docker.com/r/sojoner/database/tags?name=1.1.0) |
| 1.0.0 (PostgreSQL 19) | [Release notes](https://github.com/sojoner/irdb/releases/tag/1.0.0) | [`1.0.0-amd64`, `1.0.0-arm64`](https://hub.docker.com/r/sojoner/database/tags?name=1.0.0) |
| 0.1.3 | [Release notes](https://github.com/sojoner/irdb/releases/tag/0.1.3) | [`sojoner/database:0.1.3`](https://hub.docker.com/r/sojoner/database/tags?name=0.1.3) |
| 0.1.2 | [Release notes](https://github.com/sojoner/irdb/releases/tag/0.1.2) | [`sojoner/database:0.1.2`](https://hub.docker.com/r/sojoner/database/tags?name=0.1.2) |
| 0.1.1 | [Release notes](https://github.com/sojoner/irdb/releases/tag/0.1.1) · [Commit](https://github.com/sojoner/irdb/commit/4f90980) | [`sojoner/database:0.1.1`](https://hub.docker.com/r/sojoner/database/tags?name=0.1.1) |
| 0.1.0 | [Commit](https://github.com/sojoner/irdb/commit/b60627b) | [`sojoner/database:0.1.0`](https://hub.docker.com/r/sojoner/database/tags?name=0.1.0) |
| 0.0.1 | [Release notes](https://github.com/sojoner/irdb/releases/tag/v0.0.1) | — |

- All releases: <https://github.com/sojoner/irdb/releases>
- Docker Hub repository: <https://hub.docker.com/r/sojoner/database>
- Available tags: <https://hub.docker.com/r/sojoner/database/tags>

**1.1.0 adds pg_major_clust.** An existing 1.0.0 database keeps working, but does not get the extension by itself, and keeps pg_search 0.28.3 until you run `ALTER EXTENSION pg_search UPDATE`: see [Adding pg_major_clust](docs/02-deployment.md#adding-pg_major_clust-to-an-existing-database).

**1.0.0 moves from PostgreSQL 18 to 19.** Existing data must be dumped and restored: see [Upgrading from 0.1.x](docs/02-deployment.md#upgrading-from-01x-postgresql-18-to-19).

`make compose-up` picks the image for your OS: arm64 on macOS, amd64 on Linux. If you run `docker compose` directly on a Mac, run `export IRDB_ARCH=arm64` first.

To update within the same PostgreSQL major version, pull the new tag and recreate the container:

```bash
docker compose pull
docker compose up -d
```

## Documentation

Comprehensive documentation is available in the [docs/](./docs/) directory:

1. **[Architecture Overview](./docs/01-architecture.md)** - System design, technologies, and architectural decisions
2. **[Deployment Guide](./docs/02-deployment.md)** - Docker Compose and Kubernetes deployment
3. **[Hybrid Search Deep Dive](./docs/03-hybrid-search.md)** - Implementation details, algorithm, and examples
4. **[Web Application Development](./docs/04-web-app.md)** - Building the Leptos-based UI
5. **[References & Resources](./docs/05-references.md)** - Papers, documentation, and learning resources
6. **[Testing Guide](./docs/06-testing.md)** - Testing and coverage notes

## License

Apache License 2.0 - See [LICENSE](./LICENSE) file for details.

This is a study project demonstrating hybrid search techniques. The code is provided as-is for learning and research purposes.

## Acknowledgments

Built with open-source technologies:

- **PostgreSQL Global Development Group** - Core database
- **ParadeDB Team** - BM25 search extension
- **pgvector Contributors** - Vector similarity search
- **Leptos Team** - Rust web framework
- **CloudNativePG Team** - Kubernetes operator
- **Rust Community** - Language and ecosystem

---
**Study Focus**: Hybrid Search in PostgreSQL & Rust
**Last Updated**: 2025-12-17

© 2025 sojoner
