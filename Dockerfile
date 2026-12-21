# syntax=docker/dockerfile:1
# Versions (bump here only)
ARG POSTGRES_VERSION=18.7
ARG POSTGRES_VARIANT=trixie
ARG PG_MAJOR_VERSION=18
ARG PARADEDB_VERSION=0.28.3
ARG PARADEDB_SHA256_AMD64=1d4841b7f2e9190cae08918136a9ffc2d1182d37cce03466b74f01d1298ae4f6
ARG PARADEDB_SHA256_ARM64=c0c16dc05d035c4c8fa41624a8bd165fda26981c71526bb8855c270392607acf
ARG PGVECTOR_VERSION=1.0.0
ARG AGE_VERSION=1.8.0

# ---- Builder: Apache AGE (compiled natively per target platform) ----
FROM postgres:${POSTGRES_VERSION}-${POSTGRES_VARIANT} AS builder
ARG PG_MAJOR_VERSION
ARG AGE_VERSION
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git build-essential bison flex \
    libreadline-dev zlib1g-dev postgresql-server-dev-${PG_MAJOR_VERSION} \
    && rm -rf /var/lib/apt/lists/*

RUN git clone --depth 1 --branch PG${PG_MAJOR_VERSION}/v${AGE_VERSION}-rc0 https://github.com/apache/age.git /tmp/age \
    && cd /tmp/age && make -j"$(nproc)" && make install

# ---- Runtime ----
FROM postgres:${POSTGRES_VERSION}-${POSTGRES_VARIANT} AS runtime
ARG PG_MAJOR_VERSION
ARG PGVECTOR_VERSION
ARG PARADEDB_VERSION
ARG PARADEDB_SHA256_AMD64
ARG PARADEDB_SHA256_ARM64
ENV DEBIAN_FRONTEND=noninteractive

# pgvector from PGDG, pg_search from the official ParadeDB release .deb
# (checksum-verified; avoids a multi-hour Rust build and works on amd64 + arm64)
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl "postgresql-${PG_MAJOR_VERSION}-pgvector=${PGVECTOR_VERSION}-*"; \
    arch="$(dpkg --print-architecture)"; \
    case "$arch" in \
      amd64) sum="${PARADEDB_SHA256_AMD64}" ;; \
      arm64) sum="${PARADEDB_SHA256_ARM64}" ;; \
      *) echo "unsupported arch: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/pg_search.deb "https://github.com/paradedb/paradedb/releases/download/v${PARADEDB_VERSION}/postgresql-${PG_MAJOR_VERSION}-pg-search_${PARADEDB_VERSION}-1PARADEDB-trixie_${arch}.deb"; \
    echo "${sum}  /tmp/pg_search.deb" | sha256sum --strict --check -; \
    apt-get install -y --no-install-recommends /tmp/pg_search.deb; \
    rm /tmp/pg_search.deb; \
    apt-get purge -y --auto-remove curl; \
    rm -rf /var/lib/apt/lists/*

COPY --from=builder /usr/lib/postgresql/${PG_MAJOR_VERSION}/lib/age.so /usr/lib/postgresql/${PG_MAJOR_VERSION}/lib/
COPY --from=builder /usr/share/postgresql/${PG_MAJOR_VERSION}/extension/age* /usr/share/postgresql/${PG_MAJOR_VERSION}/extension/

COPY postgresql.conf /etc/postgresql/postgresql.conf
COPY docker-entrypoint-initdb.d/ /docker-entrypoint-initdb.d/

# Keep the base image's root entrypoint (it fixes data-dir permissions, then drops to postgres)
CMD ["postgres", "-c", "config_file=/etc/postgresql/postgresql.conf"]
