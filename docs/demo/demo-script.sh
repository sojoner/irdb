#!/usr/bin/env bash
# IRDB 10-minute live demo.
# Pacing target: ~10:00 wall-clock; numbers [mm:ss] are cumulative.
#
# Pre-flight (NOT recorded — run BEFORE the talk):
#   make build                                   # produce sojoner/database:0.0.11
#   make create-cluster                          # 3-node kind
#   make install-operator                        # CloudNativePG
#   kind load docker-image sojoner/database:0.0.11 --name irdb-cluster
#   open LM Studio, load text-embedding-nomic-embed-text-v1.5, start server :1234
#   python3.12 -m venv .demo/.venv312 && ln -sf .venv312 .demo/.venv
#   pip install -r .demo/data/requirements.txt networkx
#
# Recording: OBS / QuickTime over a 120×32 terminal, dark theme, 18pt font.
# Cut to slide 18 just before the AUTO=1 run, cut back at the final SAY.

set -euo pipefail

NS="irdb"
MON_NS="monitoring"
HELM_RELEASE="irdb-postgres"
VENV="${BASH_SOURCE[0]%/*}/.venv"

PROMPT() { [[ "${AUTO:-0}" == "1" ]] || read -r -p $'\n▶ <enter>  '; }
SAY()    { printf '\n\033[1;36m# %s\033[0m\n' "$*"; }
RUN()    { printf '\033[2m$ %s\033[0m\n' "$*"; eval "$@"; }

# Activate venv for python commands
[[ -f "$VENV/bin/activate" ]] && source "$VENV/bin/activate"

clear
SAY "IRDB live demo — 10 minutes."
SAY "One Postgres image. BM25 + vector + graph. K8s ops via one operator."
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [00:00 – 00:45]   show the cluster + operator are already running
# ─────────────────────────────────────────────────────────────────────────────
SAY "[00:00] Cluster + operator status (built in pre-flight)."
RUN kubectl get nodes
RUN kubectl get deploy -n cnpg-system
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [00:45 – 01:45]   install monitoring first (PrometheusRule CRD required by IRDB chart)
# ─────────────────────────────────────────────────────────────────────────────
SAY "[00:45] Install kube-prometheus-stack + auto-import CNPG dashboard 20417."
SAY "(monitoring first — IRDB chart requires PrometheusRule CRD from this stack)"
RUN bash .demo/monitoring/install_monitoring.sh
pkill -f "port-forward.*kps-grafana" 2>/dev/null || true
nohup kubectl port-forward -n "$MON_NS" svc/kps-grafana 3000:80 \
    >/tmp/grafana-pf.log 2>&1 &
echo "  grafana pid=$!  http://localhost:3000  (admin / prom-operator)"
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [01:45 – 02:45]   deploy IRDB with the demo overlay (AGE + metrics enabled)
# ─────────────────────────────────────────────────────────────────────────────
SAY "[01:45] Helm install IRDB — values-dev + .demo overlay (PG18, AGE, PodMonitor)."
RUN helm upgrade --install "$HELM_RELEASE" k8s/ \
    --namespace "$NS" --create-namespace \
    -f k8s/values-dev.yaml -f .demo/k8s/values-demo.yaml
RUN kubectl wait --for=condition=Ready pod \
    -l cnpg.io/cluster=irdb-postgres-cnpg -n "$NS" --timeout=300s
RUN kubectl get pods -n "$NS"
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [02:45 – 03:15]   port-forward Postgres, apply the news schema
# ─────────────────────────────────────────────────────────────────────────────
SAY "[02:45] Port-forward Postgres, then apply news schema (BM25 + HNSW + AGE graph)."
pkill -f "port-forward.*irdb-postgres-cnpg-rw" 2>/dev/null || true
nohup kubectl port-forward -n "$NS" svc/irdb-postgres-cnpg-rw 5432:5432 \
    >/tmp/pg-pf.log 2>&1 &
echo "  postgres pid=$!"
sleep 3

# Fetch CNPG-generated password from the secret
_DB_PASS=$(kubectl get secret -n "$NS" irdb-postgres-cnpg-superuser \
    -o jsonpath='{.data.password}' | base64 -d)
export DATABASE_URL="postgres://postgres:${_DB_PASS}@localhost:5432/database"

# Create 'database' if initdb.database wasn't set (fallback for clean deploys)
PGPASSWORD="$_DB_PASS" psql -h localhost -p 5432 -U postgres \
    -c "CREATE DATABASE database OWNER postgres;" 2>/dev/null || true

RUN psql "$DATABASE_URL" -f .demo/data/01_schema.sql
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [03:15 – 04:30]   import 2k AG-News articles via LM Studio embeddings
# ─────────────────────────────────────────────────────────────────────────────
SAY "[03:15] Import 2 000 AG-News articles from HuggingFace, embed via LM Studio."
SAY "(text-embedding-nomic-embed-text-v1.5, 768d, ~40 s on M4)"
export EMBED_BASE_URL="${EMBED_BASE_URL:-http://localhost:1234}"
export EMBED_MODEL="${EMBED_MODEL:-text-embedding-nomic-embed-text-v1.5}"
RUN python3 .demo/data/02_import_news.py
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [04:30 – 05:00]   seed AGE knowledge graph from the rows we just imported
# ─────────────────────────────────────────────────────────────────────────────
SAY "[04:30] Seed news_graph (Article -[:IN_CATEGORY]-> Category, -[:MENTIONS]-> Entity)."
RUN psql "$DATABASE_URL" -f .demo/data/03_seed_graph.sql
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [05:00 – 06:30]   in-database tour: BM25 + facets + vector + Cypher
# ─────────────────────────────────────────────────────────────────────────────
SAY "[05:00] All four modalities — in psql, against the same table."
psql "$DATABASE_URL" <<'SQL'
\timing on

-- 1. BM25 keyword search
\echo '── BM25: "ai chip" ──'
SELECT id, paradedb.score(id) AS score, left(title, 60) AS title
FROM news.articles
WHERE title @@@ 'ai chip' OR body @@@ 'ai chip'
ORDER BY score DESC LIMIT 5;

-- 2. faceted counts (ParadeDB aggregation)
\echo '── facets by category ──'
SELECT c.name, count(*) FROM news.articles a
JOIN news.categories c ON c.id = a.category_id
WHERE a.title @@@ 'company' OR a.body @@@ 'company'
GROUP BY c.name ORDER BY 2 DESC;

-- 3. vector similarity (ANN)
\echo '── vector: nearest 5 to a random query ──'
WITH q AS (SELECT embedding AS v FROM news.articles
           ORDER BY random() LIMIT 1)
SELECT a.id, left(a.title, 60), 1 - (a.embedding <=> q.v) AS sim
FROM news.articles a, q
ORDER BY a.embedding <=> q.v LIMIT 5;

-- 4. Apache AGE — n-hop graph traversal
LOAD 'age';
SET search_path = ag_catalog, "$user", public;

\echo '── graph: most-mentioned entities in Sci/Tech ──'
SELECT * FROM cypher('news_graph', $$
  MATCH (a:Article)-[:IN_CATEGORY]->(:Category {name:'Sci/Tech'}),
        (a)-[:MENTIONS]->(e:Entity)
  RETURN e.name, count(a) AS n
  ORDER BY n DESC LIMIT 10
$$) AS (name agtype, n agtype);
SQL
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [06:30 – 08:00]   Python retrieval — produces PNG visualisations
# ─────────────────────────────────────────────────────────────────────────────
SAY "[06:30] Python — run 4 retrieval modes, compare latency + overlap, render charts."
RUN python3 .demo/queries/retrieve_and_plot.py "ai chip startup raises funding"
RUN ls -lh .demo/queries/out/
SAY "On stage — open these PNGs in Quick Look:"
echo "    open .demo/queries/out/latency.png"
echo "    open .demo/queries/out/overlap.png"
echo "    open .demo/queries/out/graph.png"
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [08:00 – 09:30]   Grafana tour — CloudNativePG dashboard 20417
# ─────────────────────────────────────────────────────────────────────────────
SAY "[08:00] Open Grafana → CloudNativePG dashboard. Show:"
SAY "  • replication lag (sync replicas)"
SAY "  • transactions/sec, query latency p95"
SAY "  • db size, cache hit ratio"
SAY "  • our import job is visible as a write spike"
echo "    open http://localhost:3000   (admin / prom-operator)"
PROMPT

# ─────────────────────────────────────────────────────────────────────────────
# [09:30 – 10:00]   wrap
# ─────────────────────────────────────────────────────────────────────────────
SAY "[09:30] Recap — one image, four query languages, one operator, one ops surface."
SAY "Repo:        github.com/sojoner/irdb"
SAY "Reproduce:   make setup-all && bash .demo/demo-script.sh"
SAY "Sovereignty: every component is OSS (Apache 2.0 / PostgreSQL / MIT)."

# Optional cleanup (NOT recorded):
#   kill $(jobs -p) 2>/dev/null || true
#   make clean-all
