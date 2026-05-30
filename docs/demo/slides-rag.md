---
marp: true
theme: default
paginate: true
size: 16:9
title: "IRDB — One Platform. Three Retrieval Capabilities."
author: Sojoner
style: |
  section { font-size: 1.4rem; }
  section.lead h1 { font-size: 2.8rem; }
  section.lead h2 { font-size: 1.6rem; color: #555; }
  section.lead p  { font-size: 1.1rem; color: #777; }
  h2 { border-bottom: 2px solid #0d6efd; padding-bottom: 0.2em; margin-bottom: 0.5em; }
  table { font-size: 1.1rem; }
  code { font-size: 0.88rem; }
---

<!-- _class: lead -->

# IRDB
## One Platform. Three Retrieval Capabilities.

PostgreSQL on Kubernetes — keyword · vectors · graph — one pod, one operator

`github.com/sojoner/irdb` · Sojoner · 2026

---

## Agenda

| Time | Section |
|---|---|
| 5 min | **Motivation** — cognitive load, platform ops, the polyglot tax |
| 5 min | **BM25 / Keyword Search** — pg_search, ParadeDB, `@@@` operator |
| 5 min | **Vector Semantic Search** — pgvector, HNSW, local embeddings |
| 5 min | **Graph Traversal** — Apache AGE, openCypher, tri-modal fusion |
| 5 min | **Results & Learnings** — numbers, cost story, takeaways |

**One claim:** three specialised databases collapse into three `CREATE EXTENSION` lines.

---

## The problem — cognitive load multiplies with every system

| what you reach for | system |
|---|---|
| Keyword / full-text search | Elasticsearch · Solr |
| Semantic / vector search | Pinecone · Qdrant · Weaviate |
| Knowledge graph | Neo4j · Neptune |
| Your actual data | PostgreSQL |

**4 runtimes · 4 SLAs · 4 backup runbooks · 4 on-call rotations · 4 vendor invoices**

Every extra system multiplies ops cost, sync pipelines, and failure modes.
Your platform engineers carry **all of it** — even the parts product never asked for.

---

## The answer — constrain the base, extend with SQL

> **One storage engine. One operations surface. Four query modalities.**

| Capability | Extension | Query |
|---|---|---|
| Keyword / BM25 | ParadeDB `pg_search` 0.22 | `title @@@ 'ai chip'` |
| Vector ANN (HNSW) | `pgvector` 0.8 | `embedding <=> $vec` |
| Property graph | Apache AGE 1.7 | openCypher `MATCH` |
| Relational / OLTP | PostgreSQL 18 | SQL |

Three `CREATE EXTENSION` lines. No new runtime. No new vendor contract.
**CloudNativePG** manages N clusters from one Kubernetes deployment.

---

## Architecture — what is running right now

![bg right:55%](./e2e/artifacts/g-k8s-irdb-pods-new.png)

```
kind / EKS / AKS / GKE
CloudNativePG operator
├─ irdb-postgres-cnpg-1 (primary)
├─ irdb-postgres-cnpg-2 (sync replica)
└─ irdb-postgres-cnpg-3 (sync replica)

kube-prometheus-stack
└─ Grafana → IRDB dashboards
```

`make setup-all` — **≈ 5 minutes** on a laptop.

---

## The knowledge base — 2 000 articles, local model, one table

**Data:** HuggingFace `ag_news` — 2 000 news articles, 4 categories
**Embedding:** `nomic-embed-text-v1.5` via LM Studio — 768-dim, runs on a laptop GPU, free
**Storage:** one `news.articles` table — HNSW index + BM25 index + AGE graph

| metric | value |
|---|---|
| Rows | **2 000** articles |
| DB size | **33 MB** cold |
| HNSW vector index | **8 MB** (768-dim cosine, ef=64) |
| BM25 index | **4 MB** (ParadeDB pg_search) |
| Knowledge graph | **5 629** entities · **9 634** MENTIONS edges |

No external embedding API. No external vector store. No external graph DB.

---

<!-- _class: lead -->

# Part 1 — BM25 Keyword Search
## pg_search · ParadeDB · `@@@` operator · 5 minutes

---

## BM25 — what it is and when to use it

**pg_search** (ParadeDB 0.22) implements BM25 natively inside PostgreSQL.

- Custom `@@@` operator — integrates directly with the query planner
- `paradedb.score(id)` — returns the BM25 relevance score per row
- Supports **facet aggregations** alongside full-text queries
- Index built with `USING bm25` — no external search engine process

**Best for:** exact terms, brand names, product codes, error messages — BM25 wins on precision.

---

## BM25 — SQL query + live results

![bg right:58%](./e2e/artifacts/q-bm25.png)

```sql
SELECT a.id,
  round(paradedb.score(a.id)::numeric, 3)
    AS bm25_score,
  c.name AS category,
  left(a.title, 55) AS title
FROM news.articles a
JOIN news.categories c
  ON c.id = a.category_id
WHERE a.title @@@ 'ai chip startup'
   OR a.body  @@@ 'ai chip startup'
ORDER BY bm25_score DESC
LIMIT 8;
```

avg **3.6 ms** · 319 calls · cache hit **100%**

---

## BM25 — Grafana: platform health + query performance

![bg right:62%](./e2e/artifacts/g-irdb-platform.png)

- **Query perf by mode** — BM25 latency labeled
- DB size · Cache hit % · Active connections
- PostgreSQL SLIs: txn/sec · WAL rate
- Pod: CPU cores · Memory RSS · Disk I/O

All metrics scraped via `kube-prometheus-stack` PodMonitor.

---

<!-- _class: lead -->

# Part 2 — Vector Semantic Search
## pgvector · HNSW · nomic-embed-text-v1.5 · 5 minutes

---

## pgvector — what it is and when to use it

**pgvector 0.8** adds a `vector` type and HNSW/IVFFlat indexes to PostgreSQL.

- `embedding <=> $vec` — cosine distance ANN query
- HNSW index: **fast approximate** nearest-neighbour, **8 MB** for 2000 × 768-dim
- **nomic-embed-text-v1.5**: open-source, 768-dim, fully local via LM Studio

**Best for:** same *idea* in different words — paraphrases, synonyms, multilingual queries.

No OpenAI API. No token costs. No data leaving the machine.

---

## pgvector — SQL query + live results

![bg right:58%](./e2e/artifacts/q-vector.png)

```sql
WITH anchor AS (
  SELECT embedding
  FROM news.articles
  WHERE title ILIKE '%Intel%chip%'
  LIMIT 1
)
SELECT a.id,
  round((1-(a.embedding <=>
    anchor.embedding))::numeric, 4)
    AS cosine_sim,
  c.name AS category,
  left(a.title, 55) AS title
FROM news.articles a
CROSS JOIN anchor
JOIN news.categories c
  ON c.id = a.category_id
ORDER BY a.embedding <=> anchor.embedding
LIMIT 8;
```

avg **4.3 ms** · HNSW 8 MB · recall **> 95%**

---

## pgvector — K8s pod metrics during query load

![bg right:62%](./e2e/artifacts/g-k8s-pod-new.png)

- CPU stays near idle — HNSW index is doing the work
- Memory working set stable
- Network: query in, results out
- **No spike** despite ANN scan over 2000 × 768-dim vectors

The index absorbs the load. The pod barely notices.

---

## pgvector — latency distribution across all modes

![bg right:55%](./e2e/artifacts/09-latency-chart.png)

- BM25 **fastest** for lexical queries (~3.6 ms avg)
- Vector latency **constant** — HNSW is O(log n)
- Hybrid: small fusion tax (+1–2 ms)
- Tri-modal: graph pre-filter adds < 3 ms cached

---

<!-- _class: lead -->

# Part 3 — Graph Traversal
## Apache AGE · openCypher · Tri-modal Fusion · 5 minutes

---

## Apache AGE — openCypher on PostgreSQL

**Apache AGE 1.7**: property graph engine inside PostgreSQL — `cypher()` function, `agtype` values.

**Knowledge graph built from the same 2 000 articles at import time:**

| element | count |
|---|---|
| Article nodes | 2 000 |
| Category nodes | 4 (World · Sports · Business · Sci/Tech) |
| Entity nodes | **5 629** (people, orgs, locations) |
| IN_CATEGORY edges | 2 000 |
| MENTIONS edges | **9 634** |

`MERGE` — idempotent inserts. Same `psycopg` connection. No graph DB driver.

---

## Apache AGE — Cypher query + live results

![bg right:58%](./e2e/artifacts/q-graph.png)

```sql
LOAD 'age';
SET search_path =
  ag_catalog, "$user", public;

SELECT * FROM cypher('news_graph',
  $$MATCH (a:Article)
      -[:MENTIONS]->(e:Entity)
    WHERE a.id IN [93, 893, 1355]
    RETURN a.id   AS article_id,
           e.name AS entity,
           labels(e)[0] AS type
    LIMIT 10$$
) AS (article_id agtype,
      entity     agtype,
      type       agtype);
```

5 629 entity nodes · 9 634 edges · sub-5 ms cached

---

## Apache AGE — tri-modal fusion: BM25 + Vector + Cypher

![bg right:58%](./e2e/artifacts/q-trimodal.png)

```sql
WITH allowed AS (   -- Cypher pre-filter
  SELECT aid::bigint AS id
  FROM cypher('news_graph',
    $$MATCH (a:Article)
        -[:IN_CATEGORY]->
        (:Category {name:'Sci/Tech'})
      RETURN a.id AS aid$$
  ) AS (aid agtype)
),
bm25_hits AS ( ... ),
vec_hits  AS ( ... )
SELECT b.id,
  (0.3*b.s + 0.7*v.s) AS fused_score,
  left(a.title, 48) AS title
FROM bm25_hits b
JOIN vec_hits v USING (id)
JOIN allowed   USING (id)
ORDER BY fused_score DESC LIMIT 8;
```

Hybrid avg **7.2 ms** · graph filter < **5 ms**

---

## Why combine? — Jaccard overlap heatmap

![bg right:55%](./e2e/artifacts/10-overlap-chart.png)

BM25 ↔ Vector Jaccard ≈ **0.2**

They retrieve **different** documents for the same query.

- Hybrid captures **both signal sets** → higher recall
- Graph pre-filter **tightens precision** — Sci/Tech only
- Tri-modal column shows the combined effect

Three signals. One SQL query. One connection string.

---

## What I measured

| Mode | Latency | Notes |
|---|---|---|
| BM25 keyword | avg **3.6 ms** | 319 queries · cache hit 100% |
| Vector ANN (HNSW) | avg **4.3 ms** | 8 MB index · 768-dim · recall > 95% |
| Hybrid fusion | avg **7.2 ms** | α = 0.3 BM25 + 0.7 vector |
| Graph traversal | **< 5 ms** cached · ~700 ms cold | 23K Cypher calls |
| Footprint | **1 pod · 1 PVC · 5 Gi** | 3-node kind cluster |

> *The polyglot tax is optional. You just watched it being declined.*

---

## Cost story — small is a feature

| | Polyglot stack | IRDB |
|---|---|---|
| Embedding | OpenAI API — pay per token | **nomic-embed-text-v1.5 (local, free)** |
| Vector store | Pinecone / Qdrant | **pgvector (same pod)** |
| Search engine | Elasticsearch | **pg_search / ParadeDB (same pod)** |
| Graph DB | Neo4j | **Apache AGE (same pod)** |
| Ops surface | 4 × backup / HA / upgrade | **1 — CloudNativePG** |
| Vendor contracts | 3–4 | **0 — all OSS, Apache 2.0** |

Removing systems **compounds** — each one removed makes the rest cheaper to operate.

---

## CloudNativePG — the ops story in Grafana

![bg right:62%](./e2e/artifacts/g-cloudnative-pg-new.png)

- Replication lag · WAL sender · Streaming replicas
- Buffer hit ratio · Seq vs index scans · Checkpoints
- Backends · Locks · Deadlocks
- Auto-discovered via CNPG PodMonitor — zero manual config

Failover, backup, upgrade — one CRD, one operator, one team.

---

## Key learnings

1. **PostgreSQL is extensible enough** — three `CREATE EXTENSION` lines replace three separate systems
2. **CloudNativePG makes it cloud-native** — one K8s operator for full Postgres lifecycle
3. **Cognitive load matters** — one query language, one connection string, one ops runbook
4. **Small models are viable** — `nomic-embed-text-v1.5` local, free, 768-dim, laptop-runnable
5. **Hybrid beats any single mode** — BM25 ↔ Vector Jaccard ≈ 0.2, signals are complementary
6. **Platform unification compounds** — each removed system shrinks ops burden and failure surface

---

## Try it · References

```bash
git clone https://github.com/sojoner/irdb && cd irdb
make setup-all      # kind cluster + CNPG + 3-pod DB + monitoring
make validate-all   # BM25 + vector + hybrid + graph assertions
make connect        # psql into the primary
```

Everything shown — cluster, data, queries, charts, slides — is generated from code.

| Project | |
|---|---|
| IRDB · CloudNativePG · ParadeDB / pg_search · pgvector | `github.com/sojoner/irdb` |
| Apache AGE | `age.apache.org` |
| nomic-embed-text-v1.5 · LM Studio | `huggingface.co/nomic-ai` · `lmstudio.ai` |
| kube-prometheus-stack | `github.com/prometheus-community/helm-charts` |

`@sojoner` · Apache 2.0 · `github.com/sojoner/irdb`
