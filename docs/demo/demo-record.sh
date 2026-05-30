#!/usr/bin/env bash
# demo-record.sh — scripted walkthrough for asciinema recording.
# Covers: K8s cluster → extensions → 2k articles → 4 retrieval modes → Grafana
#
# Record:  asciinema rec .demo/e2e/artifacts/demo.cast \
#            --title "IRDB — Sovereign Data Platform" \
#            --cols 140 --rows 40 \
#            --command "bash .demo/demo-record.sh"

set -euo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel)"
VENV="${REPO_ROOT}/.demo/.venv"
[[ -f "$VENV/bin/activate" ]] && source "$VENV/bin/activate"

_DB_PASS=$(kubectl get secret -n irdb irdb-postgres-cnpg-superuser \
    -o jsonpath='{.data.password}' 2>/dev/null | base64 -d)
export DATABASE_URL="postgres://postgres:${_DB_PASS}@localhost:5432/database"
export EMBED_BASE_URL="${EMBED_BASE_URL:-http://localhost:1234}"
export EMBED_MODEL="${EMBED_MODEL:-text-embedding-nomic-embed-text-v1.5}"

# ── palette ───────────────────────────────────────────────────────────────────
R="\033[0m"; B="\033[1m"; DIM="\033[2m"
CY="\033[36m"; GR="\033[32m"; YL="\033[33m"; BL="\033[34m"; MG="\033[35m"; RD="\033[31m"

SAY()  { printf "\n${B}${CY}# %s${R}\n" "$*"; sleep 1.2; }
RUN()  { printf "${DIM}\$ %s${R}\n" "$*"; eval "$*"; sleep 0.5; }
HR()   { printf "${DIM}%s${R}\n" "────────────────────────────────────────────────────────────────────────────────────────"; }
WAIT() { sleep "${1:-1.5}"; }
BOX()  {
    local title="$1" color="${2:-$CY}" w=86
    printf "\n${color}${B}┌─ %s %s┐${R}\n" "$title" "$(printf '─%.0s' $(seq 1 $((w - ${#title} - 4))))"
}
BOXEND() { local color="${1:-$CY}" w=86; printf "${color}${B}└%s┘${R}\n" "$(printf '─%.0s' $(seq 1 $((w - 1))))"; }

clear
# ── Banner ────────────────────────────────────────────────────────────────────
printf "${B}${CY}"
cat <<'EOF'
  ██╗██████╗ ██████╗ ██████╗
  ██║██╔══██╗██╔══██╗██╔══██╗
  ██║██████╔╝██║  ██║██████╔╝
  ██║██╔══██╗██║  ██║██╔══██╗
  ██║██║  ██║██████╔╝██████╔╝
  ╚═╝╚═╝  ╚═╝╚═════╝ ╚═════╝
EOF
printf "${R}"
printf "${B}  Sovereign Data Platform${R}  ${DIM}·  PostgreSQL 18 · ParadeDB BM25 · pgvector HNSW · Apache AGE · CloudNativePG${R}\n"
WAIT 2.5

# ── 1. Cluster ────────────────────────────────────────────────────────────────
HR
SAY "1 / 7  K8s cluster + CloudNativePG operator"
RUN "kubectl get nodes -o wide"
WAIT
RUN "kubectl get deploy -n cnpg-system"
WAIT
RUN "kubectl get cluster,pods -n irdb -o wide"
WAIT 2

# ── 2. Helm release ───────────────────────────────────────────────────────────
HR
SAY "2 / 7  Helm release — one chart, one image"
RUN "helm status irdb-postgres -n irdb | head -22"
WAIT 2

# ── 3. Extensions ─────────────────────────────────────────────────────────────
HR
SAY "3 / 7  Extensions + data — all coexisting in one PG 18 instance"
printf "${DIM}\$ psql \$DATABASE_URL${R}\n"
psql "$DATABASE_URL" 2>&1 <<'SQL'
\timing on

\echo ''
\echo '── installed extensions ──'
SELECT name, default_version AS ver,
       installed_version AS installed
FROM pg_available_extensions
WHERE installed_version IS NOT NULL
  AND name IN ('vector','pg_search','age','pg_trgm','pg_stat_statements','btree_gin')
ORDER BY name;

\echo ''
\echo '── news schema: articles, indexes, graph ──'
SELECT
  (SELECT count(*)               FROM news.articles)                          AS articles,
  pg_size_pretty(pg_database_size('database'))                                AS db_size,
  (SELECT pg_size_pretty(pg_relation_size('news.articles_embedding_hnsw')))   AS hnsw_idx,
  (SELECT pg_size_pretty(pg_relation_size('news.articles_bm25_idx')))         AS bm25_idx;
SQL
WAIT 2

# ── 4. BM25 ──────────────────────────────────────────────────────────────────
HR
SAY "4 / 7  BM25 full-text search  — relevance scoring via ParadeDB pg_search"
printf "${DIM}\$ psql \$DATABASE_URL${R}\n"
psql "$DATABASE_URL" 2>&1 <<'SQL'
\timing on

\echo ''
\echo '── BM25: query = "ai chip startup" — ranked by Okapi BM25 score ──'
SELECT id,
       round(paradedb.score(id)::numeric, 3) AS bm25_score,
       c.name                                AS category,
       left(a.title, 65)                     AS title
FROM   news.articles a
JOIN   news.categories c ON c.id = a.category_id
WHERE  a.title @@@ 'ai chip startup'
    OR a.body  @@@ 'ai chip startup'
ORDER  BY bm25_score DESC
LIMIT  8;

\echo ''
\echo '── facets: category breakdown for "ai chip startup" ──'
SELECT c.name AS category,
       count(*)                           AS hits,
       round(count(*) * 100.0
             / sum(count(*)) OVER(), 1)   AS pct
FROM   news.articles a
JOIN   news.categories c ON c.id = a.category_id
WHERE  a.title @@@ 'ai chip startup'
    OR a.body  @@@ 'ai chip startup'
GROUP  BY c.name
ORDER  BY 2 DESC;
SQL
WAIT 2

# ── 5. Vector ANN ─────────────────────────────────────────────────────────────
HR
SAY "5 / 7  Vector ANN — HNSW cosine similarity (pgvector)"
printf "${DIM}\$ psql \$DATABASE_URL${R}\n"
psql "$DATABASE_URL" 2>&1 <<'SQL'
\timing on

\echo '── HNSW nearest-neighbours to an AI/chip article ──'
WITH anchor AS (
    SELECT id, title, embedding
    FROM   news.articles
    WHERE  title ILIKE '%chip%'
      AND  title ILIKE '%Intel%'
    ORDER  BY random() LIMIT 1
)
SELECT a.id,
       round((1 - (a.embedding <=> anchor.embedding))::numeric, 4) AS cosine_sim,
       c.name                                                        AS category,
       left(a.title, 62)                                             AS title
FROM   news.articles a
CROSS JOIN anchor
JOIN   news.categories c ON c.id = a.category_id
ORDER  BY a.embedding <=> anchor.embedding
LIMIT  8;
SQL
WAIT 2

# ── 6. Cypher graph ───────────────────────────────────────────────────────────
HR
SAY "6 / 7  Apache AGE — openCypher graph traversal over the same table"
printf "${DIM}\$ psql \$DATABASE_URL${R}\n"
psql "$DATABASE_URL" 2>&1 <<'SQL'
\timing on
LOAD 'age';
SET search_path = ag_catalog, "$user", public;

\echo ''
\echo '── top entities mentioned in Sci/Tech (Cypher MATCH + RETURN) ──'
SELECT * FROM cypher('news_graph', $$
  MATCH (a:Article)-[:IN_CATEGORY]->(:Category {name:'Sci/Tech'}),
        (a)-[:MENTIONS]->(e:Entity)
  RETURN e.name   AS entity,
         count(a) AS articles
  ORDER BY articles DESC LIMIT 12
$$) AS (entity agtype, articles agtype);

\echo ''
\echo '── 2-hop: entities co-mentioned with "Intel" in Business ──'
SELECT * FROM cypher('news_graph', $$
  MATCH (e1:Entity {name:'Intel'})<-[:MENTIONS]-(a:Article)
           -[:IN_CATEGORY]->(:Category {name:'Business'}),
        (a)-[:MENTIONS]->(e2:Entity)
  WHERE e2.name <> 'Intel'
  RETURN e2.name AS co_entity, count(a) AS shared_articles
  ORDER BY shared_articles DESC LIMIT 8
$$) AS (co_entity agtype, shared_articles agtype);
SQL
WAIT 2

# ── 7. Python 4-mode retrieval ────────────────────────────────────────────────
HR
SAY "7 / 7  Python — 4 retrieval modes, latency benchmarked, charts generated"
printf "${DIM}\$ python3 .demo/queries/retrieve_and_plot.py \"ai chip startup raises funding\"${R}\n"
python3 "${REPO_ROOT}/.demo/queries/retrieve_and_plot.py" \
    "ai chip startup raises funding" 2>&1
WAIT 1

# ── Summary ───────────────────────────────────────────────────────────────────
HR
BOX "IRDB — Everything you just saw runs in ONE PostgreSQL pod" "$GR"
printf "\n"
printf "  ${BL}${B}BM25 full-text${R}      Okapi BM25, faceted counts, sub-5 ms   ${BL}(ParadeDB pg_search 0.22)${R}\n"
printf "  ${MG}${B}Vector ANN${R}          HNSW cosine, 768-dim nomic embeddings   ${MG}(pgvector 0.8)${R}\n"
printf "  ${YL}${B}Hybrid re-rank${R}      BM25 × vector fusion, tunable α         ${YL}(pure SQL)${R}\n"
printf "  ${GR}${B}Tri-modal graph${R}     + Apache AGE Cypher category filter      ${GR}(AGE 1.7)${R}\n"
printf "\n"
printf "  ${DIM}Operator:    CloudNativePG  ·  one CRD, auto-failover, PodMonitor${R}\n"
printf "  ${DIM}Monitoring:  Grafana + Prometheus  ·  open http://localhost:3000${R}\n"
printf "  ${DIM}Evidence:    .demo/e2e/artifacts/gallery.html${R}\n"
printf "  ${DIM}Reproduce:   make setup-all && bash .demo/demo-script.sh${R}\n"
printf "\n"
BOXEND "$GR"
WAIT 3
