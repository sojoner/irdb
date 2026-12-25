# syntax=docker/dockerfile:1
# Versions (bump here only)
ARG POSTGRES_VERSION=19.0
ARG POSTGRES_VARIANT=trixie
ARG PG_MAJOR_VERSION=19
ARG PARADEDB_VERSION=0.28.4
ARG PARADEDB_SHA256_AMD64=079af6bbc0b58a5a8c5b5b15b02e50b0fbc9354d0411410363228e192242482f
ARG PARADEDB_SHA256_ARM64=f134042e357bd6bc4a7c20f1a04f4bf8a34c5855ff3a87b45df535cf6dbf3be4
ARG PGVECTOR_VERSION=1.0.0
ARG AGE_VERSION=1.8.0
# Commit of the tag v0.0.4-alpha
ARG PG_MAJOR_CLUST_VERSION=0.0.4
ARG PG_MAJOR_CLUST_COMMIT=3695737be606f72153832fbcbc66945da67f72fe
# At least rust-version in the extension's Cargo.toml, and exactly its pgrx version
ARG RUST_VERSION=1.99.1
ARG PGRX_VERSION=0.20.1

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

# ---- Source: pg_major_clust ----
# While the repository is private, a build needs one of:
#   GIT_AUTH_TOKEN=... docker buildx build --secret id=GIT_AUTH_TOKEN ...
#   docker buildx build --build-context pg_major_clust_src=<checkout of that commit> ...
FROM scratch AS pg_major_clust_src
ARG PG_MAJOR_CLUST_COMMIT
ADD https://github.com/sojoner/pg-major-clust.git#${PG_MAJOR_CLUST_COMMIT} /

# ---- Builder: pg_major_clust (Rust, compiled natively per target platform) ----
FROM rust:${RUST_VERSION}-slim-${POSTGRES_VARIANT} AS rust

FROM postgres:${POSTGRES_VERSION}-${POSTGRES_VARIANT} AS clust-builder
ARG PG_MAJOR_VERSION
ARG PGRX_VERSION
ENV DEBIAN_FRONTEND=noninteractive
COPY --from=rust /usr/local/rustup /usr/local/rustup
COPY --from=rust /usr/local/cargo /usr/local/cargo
ENV RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/usr/local/cargo PATH=/usr/local/cargo/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates build-essential pkg-config clang libclang-dev libicu-dev postgresql-server-dev-${PG_MAJOR_VERSION} \
    && rm -rf /var/lib/apt/lists/*
RUN cargo install --locked cargo-pgrx --version ${PGRX_VERSION} \
    && cargo pgrx init --pg${PG_MAJOR_VERSION} /usr/bin/pg_config

COPY --from=pg_major_clust_src / /src
WORKDIR /src
RUN cargo pgrx install --release --pg-config /usr/bin/pg_config

# ---- Runtime ----
FROM postgres:${POSTGRES_VERSION}-${POSTGRES_VARIANT} AS runtime
ARG PG_MAJOR_VERSION
ARG PGVECTOR_VERSION
ARG PARADEDB_VERSION
ARG PARADEDB_SHA256_AMD64
ARG PARADEDB_SHA256_ARM64
ARG PG_MAJOR_CLUST_VERSION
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

# The versioned file name makes the build fail if the commit and PG_MAJOR_CLUST_VERSION do not match
COPY --from=clust-builder /usr/lib/postgresql/${PG_MAJOR_VERSION}/lib/pg_major_clust.so /usr/lib/postgresql/${PG_MAJOR_VERSION}/lib/
COPY --from=clust-builder \
    /usr/share/postgresql/${PG_MAJOR_VERSION}/extension/pg_major_clust.control \
    /usr/share/postgresql/${PG_MAJOR_VERSION}/extension/pg_major_clust--${PG_MAJOR_CLUST_VERSION}.sql \
    /usr/share/postgresql/${PG_MAJOR_VERSION}/extension/

COPY postgresql.conf /etc/postgresql/postgresql.conf
COPY docker-entrypoint-initdb.d/ /docker-entrypoint-initdb.d/

# Keep the base image's root entrypoint (it fixes data-dir permissions, then drops to postgres)
CMD ["postgres", "-c", "config_file=/etc/postgresql/postgresql.conf"]
