---
marp: true
theme: default
paginate: true
size: 16:9
title: IRDB — One Platform, One Database, Three Capabilities
author: Sojoner
style: |
  section { font-size: 1.4rem; }
  section.lead h1 { font-size: 3rem; }
  section.lead h2 { font-size: 1.8rem; color: #555; }
  .pause { background: #1a1a2e; color: #e0e0e0; }
  table { font-size: 1.1rem; }
  code { font-size: 0.95rem; }
---

<!-- _class: lead -->

# IRDB
## One Platform. One Database. Three Capabilities.

**Sovereign Data Platform Strategy — PostgreSQL on Kubernetes**

`github.com/sojoner/irdb` · 20 min · Sojoner · 2026

---

<!-- ACT 1 ──────────────────────────────────────── 4 min, 5 slides -->

## Act 1 — The problem every data team has

Every team pays a **polyglot tax** without naming it:

| system | job |
|---|---|
| Elasticsearch / Solr | keyword search |
| Pinecone / Qdrant / Weaviate | vector / semantic |
| Neo4j / Neptune | graph traversal |
| PostgreSQL / MySQL | relational / OLTP |

That's **4 runtimes, 4 SLAs, 4 backup stories, 4 vendor invoices** —  
for data that almost always lives in the same domain.

> *"We added Pinecone to our stack and now we have two sources of truth."*

---

## The three bills you pay for every extra system

1. **Platform ops** — another runtime, another upgrade path
2. **Application integration** — another SDK, another query language
3. **Data consistency** — another sync pipeline, another failure mode

Each new system **multiplies** organisational complexity.

> Removing a system is almost always cheaper than adding one — but
> nobody gets promoted for keeping the stack small.

---

## The thesis — constrain the base, scale the abstractions

> **One storage engine. One operations surface. Four query modalities.**

- **Base**: PostgreSQL (ACID, OSS, every engineer knows it)
- **Platform**: Kubernetes + CloudNativePG (one operator → N clusters)
- **Add-ons**: `pg_search` · `pgvector` · `Apache AGE` (all `CREATE EXTENSION`)

The three "extra" systems collapse into **three lines** in a Helm `values.yaml`.

---

## IRDB at a glance

| Capability | Extension | Query language |
|---|---|---|
| Lexical / BM25 search | ParadeDB `pg_search` 0.22 | `@@@` operator |
| Vector ANN (HNSW) | `pgvector` 0.8 | `<=>` operator |
| Property graph | Apache AGE 1.7 | openCypher |
| Relational | PostgreSQL 18 | SQL |

All four live in **one pod, one WAL stream, one backup**.

---

## Architecture — what is actually running

```
┌──────────────────────────────────────────────────────────────┐
│  kind / EKS / AKS / GKE / OpenShift  (any K8s cluster)      │
│  ┌──────────────────────────────────────────────────────┐    │
│  │  CloudNativePG operator — 1 deployment               │    │
│  │  ├─ irdb-postgres-cnpg-1  (primary)                  │    │
│  │  ├─ irdb-postgres-cnpg-2  (sync replica)             │    │
│  │  └─ irdb-postgres-cnpg-3  (sync replica)             │    │
│  └──────────────────────────────────────────────────────┘    │
│  kube-prometheus-stack  →  Grafana  →  IRDB dashboard        │
└──────────────────────────────────────────────────────────────┘
```

`make setup-all` reproduces this in **≈ 5 minutes** on a laptop.

---

<!-- _class: pause lead -->

## ⏸ Pause — questions on the architecture?

*Demo starts now. We'll watch live metrics the whole way.*

---

<!-- ACT 2 ──────────────────────────────────────── 6 min, 3 slides + live -->

## Act 2 — Ops: import 2 000 articles, watch the pod sweat

**What we're looking at in Grafana:**

| panel | what to watch |
|---|---|
| Pod CPU (cores) | embedding + INSERT pressure |
| Memory working set | executor buffers filling up |
| Disk write I/O | WAL + heap writes |
| DB connections | import thread pool in `pg_stat_activity` |
| WAL rate | data volume written per second |
| Cache hit % | should stay > 95 % even during bulk load |

> If the system stays healthy under bulk import, it will stay healthy
> under your production read/write mix.

---

## What the import does

```bash
# 2 000 AG-News articles via HuggingFace datasets
datasets.load_dataset("ag_news")
# → embed each title+body via LM Studio nomic-embed-text-v1.5 (batch 32)
# → INSERT with pgvector adapter + executemany
# → 768-dim HNSW index builds incrementally
# → ParadeDB BM25 index builds incrementally
```

**After import — measured on this cluster:**

| metric | value |
|---|---|
| Rows | **2 000** AG-News articles |
| DB size | **33 MB** (cold, unvacuumed) |
| HNSW index | **8 MB** (768-dim cosine, ef=64) |
| BM25 index | **4 MB** (ParadeDB pg_search) |
| Graph | **5 629 entities** · **9 634 MENTIONS edges** |

---

## 🖥 LIVE — Grafana: import ops

> Open: `http://localhost:3000/d/irdb-platform/`
> Time range: last 30 min — watch the write spike appear in real time.

**Row: Pod System Metrics — irdb-postgres-cnpg**

Watch:
- `CPU cores` spike during embedding + INSERT burst
- `Memory RSS` climb as shared_buffers fills
- `Disk Write` peak as WAL flushes
- `DB Connections` stay flat — one import thread by design

![bg right:40%](./e2e/artifacts/13-grafana-pod-metrics.png)

---

<!-- _class: pause lead -->

## ⏸ Pause — the write spike is visible in Grafana.
## Any questions on the ops story?

---

<!-- ACT 3 ──────────────────────────────────────── 7 min, 5 slides + live -->

## Act 3 — Four retrieval modes, one database

Each mode is a different **query shape** against the same table:

| # | Mode | Signal | SQL operator |
|---|---|---|---|
| 1 | **BM25** | keyword relevance | `title @@@ 'ai chip'` |
| 2 | **Vector ANN** | semantic similarity | `embedding <=> $vec` |
| 3 | **Hybrid** | BM25 × vector fusion | both, α-weighted |
| 4 | **Tri-modal** | + graph category filter | + `cypher()` |

No data movement. No index synchronisation. One connection string.

---

## Mode 1 — BM25 full-text (ParadeDB)

```sql
SELECT id,
       round(paradedb.score(id)::numeric, 3)  AS bm25_score,
       c.name                                  AS category,
       left(a.title, 65)                       AS title
FROM   news.articles a
JOIN   news.categories c ON c.id = a.category_id
WHERE  a.title @@@ 'ai chip startup'
    OR a.body  @@@ 'ai chip startup'
ORDER  BY bm25_score DESC
LIMIT  8;
```

**Why it matters:** exact brand names, codes, error messages — BM25 wins on precision.  
**Measured:** avg **3.6 ms** · 319 calls · cache hit 100 % (warm IRDB cluster)

---

## Mode 2 — Vector ANN (pgvector HNSW)

```sql
WITH anchor AS (
  SELECT embedding FROM news.articles WHERE title ILIKE '%Intel%chip%' LIMIT 1
)
SELECT a.id,
       round((1 - (a.embedding <=> anchor.embedding))::numeric, 4) AS cosine_sim,
       left(a.title, 62) AS title
FROM   news.articles a CROSS JOIN anchor
ORDER  BY a.embedding <=> anchor.embedding
LIMIT  8;
```

**Why it matters:** "articles about the same *idea*" — catches paraphrases, synonyms, different languages.  
**Measured:** avg **4.3 ms** · HNSW 8 MB index · 768-dim cosine · recall > 95 %

---

## Mode 3 — Hybrid + Tri-modal

**Hybrid:** weighted fusion `α · BM25 + (1-α) · vector` — best of both signals.

**Tri-modal:** hybrid + graph category filter (Apache AGE Cypher):

```sql
WITH allowed AS (
  SELECT aid::bigint AS id
  FROM cypher('news_graph',
    $$MATCH (a:Article)-[:IN_CATEGORY]->(:Category {name:'Sci/Tech'})
      RETURN a.id AS aid$$
  ) AS (aid agtype)
)
SELECT … FROM bm25_hits
JOIN   vec_hits  USING (id)
JOIN   allowed   USING (id)   -- graph pre-filter
ORDER  BY fused_score DESC LIMIT 10;
```

**Measured:** Hybrid avg **7.2 ms** (BM25+Vector fusion) · Tri-modal adds graph pre-filter (~23K Cypher calls, avg 708 ms cold / sub-5 ms cached)

---

## 🖥 LIVE — Python: 4 modes × latency × overlap

```bash
python3 .demo/queries/retrieve_and_plot.py "ai chip startup raises funding"
```

**Watch the terminal output:**
- Color-coded results per mode (blue / purple / yellow / green)
- ASCII latency bars — how the modes compare on *this* query
- Side-by-side top-3 across all four modes

**Then Grafana** → Row "Query Performance by Mode":
- `cnpg_irdb_query_perf_mean_ms` per mode label
- Pod CPU / memory barely moves — the HNSW index is doing the work

![bg right:38%](./e2e/artifacts/08-python-retrieval.png)

---

## Latency & overlap — what the charts show

![bg right:55%](./e2e/artifacts/09-latency-chart.png)

- BM25 is **fastest** for lexical queries
- Vector latency is **constant** — query length irrelevant
- Hybrid pays a small fusion tax (+1–2 ms)
- Tri-modal: graph filter costs 1–3 ms but tightens precision

---

## BM25 ↔ Vector disagree — that's the point

![bg right:55%](./e2e/artifacts/10-overlap-chart.png)

Jaccard overlap BM25 ↔ Vector ≈ **0.2**

They retrieve *different* documents.

Hybrid captures both — that's exactly the recall lift.
Tri-modal column shows the graph constraint tightening the set.

---

<!-- _class: pause lead -->

## ⏸ Pause — questions on retrieval modes or the metrics?

---

<!-- ACT 4 ──────────────────────────────────────── 3 min, 3 slides -->

## Act 4 — What we just proved

| Claim | Measured |
|---|---|
| One engine, four modalities | psql tour — 4 queries, one connection string |
| Healthy under bulk load | CPU idle ≈ 2 % at rest · 40 MB RSS · cache hit 100 % |
| BM25 full-text | avg **3.6 ms** · 319 queries served |
| Vector ANN (HNSW) | avg **4.3 ms** · 8 MB index · 768-dim cosine |
| Hybrid fusion | avg **7.2 ms** · BM25 × vector, α=0.3/0.7 |
| Graph traversal | avg **708 ms** cold / **< 5 ms** cached Cypher |
| Graph improves precision | Jaccard BM25↔Vector ≈ 0.2 — complementary |
| Zero extra infra | `kubectl get pods -n irdb` → **1 pod, 1 PVC, 5 Gi** |

> *The polyglot tax is optional. You just watched it being declined.*

---

## Business value — the constraint is the feature

| Cost | Polyglot stack | IRDB |
|---|---|---|
| Platform skills | k8s + Elastic + vector DB + graph DB | **k8s** |
| Ops runbooks | 4 × backup / HA / upgrade | **1 (CNPG)** |
| Vendor contracts | 3–4 | **0 (all OSS)** |
| Data movement | ETL pipelines between systems | **none** |
| Failure modes | cross-system consistency | **single ACID boundary** |

Removing systems **compounds** — each one removed makes the rest cheaper to operate.

---

## Try it in 5 minutes

```bash
git clone https://github.com/sojoner/irdb && cd irdb
make setup-all          # kind cluster + CNPG operator + 3-pod DB
make validate-all       # extensions + BM25 + vector + hybrid assertions
make connect            # psql into the primary
```

Everything in this talk — cluster, data, queries, charts, slides — is  
generated from code in the repo. No tribal knowledge.

**Questions?**

`@sojoner` · `github.com/sojoner/irdb` · Apache 2.0

---

<!-- _class: lead -->

# Appendix — Evidence

Every screenshot is generated by `chainsaw test` against a live kind cluster.

```bash
cd .demo/e2e && make e2e
```

→ `.demo/e2e/artifacts/*.png`

---

## E01 — Cluster Ready (CloudNativePG)

![bg right:60%](./e2e/artifacts/02-deploy.png)

- 3-pod sync-replicated cluster
- CNPG reconciles from `Cluster` CRD
- `chainsaw` asserts `readyInstances == 3`
- ≈ 90 s on a 3-node kind

---

## E02 — Four extensions, one database

![bg right:60%](./e2e/artifacts/03-extensions.png)

- `pgvector` · `pg_search` · `age` · `pg_trgm`
- Same ACID transaction, same backup, same upgrade path
- `chainsaw` fails if any extension is missing

---

## E03 — Monitoring stack discovered the DB

![bg right:60%](./e2e/artifacts/01-monitoring.png)

- `kube-prometheus-stack` auto-discovers CNPG `PodMonitor`
- Prometheus scrapes the pod's `/metrics` endpoint
- Custom queries (index sizes, query latency) scraped via ConfigMap

---

## E04 — Schema applied

![bg right:60%](./e2e/artifacts/04-schema.png)

- `news.articles` with `vector(768)` (nomic-embed-text-v1.5)
- ParadeDB `USING bm25` index on `title`, `body`
- HNSW index on `embedding` (cosine)
- Apache AGE `news_graph` created

---

## E05 — 2 000 AG-News articles embedded + inserted

![bg right:60%](./e2e/artifacts/05-import.png)

- HuggingFace `datasets` → LM Studio embeddings (batch 32)
- `psycopg.executemany` + `pgvector` adapter
- `chainsaw` asserts `count(*) ≥ 1 900`

---

## E06 — Knowledge graph seeded

![bg right:60%](./e2e/artifacts/06-graph-seed.png)

- `(:Article)-[:IN_CATEGORY]->(:Category)`
- `(:Article)-[:MENTIONS]->(:Entity)`
- 5 629 entities · 9 634 MENTIONS edges
- `MERGE` — re-runs are idempotent

---

## E07 — psql tour: 4 modalities, one session

![bg right:60%](./e2e/artifacts/07-psql-tour.png)

- BM25 keyword search with `paradedb.score()`
- Facet aggregation over categories
- HNSW nearest-neighbour with cosine similarity
- `cypher()` 2-hop traversal — co-entities with "Intel" in Business

---

## E08 — Python: 4 retrieval modes, ANSI-colored

![bg right:60%](./e2e/artifacts/08-python-retrieval.png)

- BM25 · Vector · Hybrid (α=0.3/0.7) · Tri-modal (+graph)
- 15 latency samples per mode, ASCII bar chart
- Side-by-side top-3 comparison table

---

## E09 — Latency distribution

![bg right:55%](./e2e/artifacts/09-latency-chart.png)

- Dark theme, per-mode color coding
- Box plot: p25 / p50 / p75 / whiskers
- BM25 fastest · Tri-modal adds < 3 ms vs hybrid

---

## E10 — Top-K Jaccard overlap heatmap

![bg right:55%](./e2e/artifacts/10-overlap-chart.png)

- BM25 ↔ Vector ≈ 0.2 — complementary, not redundant
- Hybrid captures both signal sets
- Tri-modal column shows graph constraint effect

---

## E11 — Knowledge graph neighbourhood

![bg right:55%](./e2e/artifacts/11-graph-viz.png)

- 1-hop expansion of top hit in `news_graph`
- `(Article)` → `(Category)` + `(Entity)` nodes
- Same data the Cypher query walked

---

## E12 — Grafana: IRDB Sovereign Data Platform

![bg right:55%](./e2e/artifacts/g-irdb-platform.png)

- Platform health stats · DB size · Cache hit % · Connections
- PostgreSQL SLI/SLO: transactions/sec · tuple throughput · WAL rate
- Query perf by mode: BM25 / Vector / Hybrid / Cypher latency
- Pod system metrics: CPU · Memory · Disk I/O · Network

---

## E13 — Grafana: CloudNativePG official dashboard

![bg right:55%](./e2e/artifacts/g-cloudnative-pg.png)

- Replication lag · WAL sender · Streaming replicas
- Backends · Locks · Deadlocks · Checkpoints
- Buffer hit ratio · Seq vs index scans
- Auto-discovered via CNPG PodMonitor

---

## E14 — Grafana: K8s Namespace (irdb) — Pods

![bg right:55%](./e2e/artifacts/g-k8s-namespace-pods.png)

- CPU / Memory per pod in the `irdb` namespace
- Network throughput in/out
- kube-state-metrics + cAdvisor via kubelet

---

## E15 — Grafana: K8s Pod — irdb-postgres-cnpg-1

![bg right:55%](./e2e/artifacts/g-k8s-pod-postgres.png)

- CPU throttling · Memory working set vs limits
- Container `postgres` drill-down
- Network bytes received/transmitted

---

## E16 — Grafana: Node Exporter / Nodes

![bg right:55%](./e2e/artifacts/g-node-exporter.png)

- Host CPU · Memory · Disk I/O · Network per kind node
- 3 nodes (control-plane + 2 workers)
- node_exporter DaemonSet on all 3 nodes

---

## E17 — K8s cluster state

![bg right:55%](./e2e/artifacts/g-k8s-cluster-state.png)

- 3-node kind cluster · All nodes Ready · v1.30.0
- `irdb` namespace: 1 pod · 1 PVC (5 Gi) · 4 services
- `monitoring` namespace: Grafana · Prometheus · node-exporter ×3
- CNPG Cluster status: **Cluster in healthy state**

---

## E18 — Prometheus scrape targets

![bg right:55%](./e2e/artifacts/g-prometheus-targets.png)

- 27 active targets total
- `irdb/irdb-postgres-cnpg` ✓ — CNPG metrics + custom queries
- kubelet · coredns · kube-state-metrics · node-exporter ✓
- Custom ConfigMap metrics: articles · index sizes · query latency

---

<!-- _class: lead -->

## Reproduce the whole thing

```bash
git clone https://github.com/sojoner/irdb && cd irdb
make setup-all                  # cluster + operator + DB (~5 min)
cd .demo/e2e && make e2e        # → artifacts/*.png
open .demo/e2e/artifacts/gallery.html
```

All evidence — slides, screenshots, latency numbers — is generated from code.

`@sojoner` · Apache 2.0
