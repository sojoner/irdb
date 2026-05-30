# IRDB — 20-min Talk + 10-min Live Demo

Materials for the **"Sovereign Data Platform: One Postgres, Three Capabilities"** talk.

## Files

| Path | Purpose |
|---|---|
| `slides.md` | 22-slide Marp deck (~20 min) |
| `demo-script.sh` | 10-min live demo orchestrator with pacing markers |
| `k8s/values-demo.yaml` | Helm overlay — enables AGE in `postInitApplicationSQL` + CNPG `monitoring.podMonitorEnabled` |
| `monitoring/install_monitoring.sh` | Installs `kube-prometheus-stack` + ships Grafana **CloudNativePG dashboard 20417** as a sidecar-discovered ConfigMap |
| `data/01_schema.sql` | `news.articles` (BM25 + HNSW + AGE `news_graph`) |
| `data/02_import_news.py` | Streams 2 000 HuggingFace **`ag_news`** rows → embeds via LM Studio → bulk insert |
| `data/03_seed_graph.sql` | Builds `(Article)-[:IN_CATEGORY]->(Category)` + `(Article)-[:MENTIONS]->(Entity)` |
| `data/requirements.txt` | Python deps for importer + viz |
| `queries/retrieve_and_plot.py` | 4 retrieval modes (BM25, vector, hybrid, tri-modal) + matplotlib charts |
| `e2e/` | **Kyverno Chainsaw** test suite — runs the entire demo + captures 13 PNGs for the slides (see `e2e/README.md`) |

## Demo data choices

- **Dataset**: HuggingFace [`ag_news`](https://huggingface.co/datasets/ag_news), test split, first 2 000 rows. 4 balanced categories (World / Sports / Business / Sci-Tech) → perfect for BM25 facet aggregation and graph category edges.
- **Embeddings**: LM Studio OpenAI-compatible server at `http://localhost:1234`, model `text-embedding-nomic-embed-text-v1.5` (**768 dims**, matches `vector(768)` in `01_schema.sql`). Override via `EMBED_BASE_URL` / `EMBED_MODEL` env vars.
- **Monitoring**: `kube-prometheus-stack` (Helm) + Grafana dashboard ID **20417** (CloudNativePG) imported as a sidecar ConfigMap. Replication lag, qps, db size, cache hit ratio all visible during the import.

## Pre-flight (NOT recorded)

```bash
# 1. build & cluster
make clean-all || true
make build                          # produces sojoner/database:0.0.11
make create-cluster                 # 3-node kind
make install-operator               # CloudNativePG into cnpg-system
make retag-image load-image         # ship image into kind

# 2. embeddings — start LM Studio, load nomic-embed-text-v1.5, server :1234
#    (or: export EMBED_BASE_URL=https://your-openai-compat-endpoint)

# 3. Python tooling
python -m venv .demo/.venv && source .demo/.venv/bin/activate
pip install -r .demo/data/requirements.txt
pip install networkx                # optional, for graph PNG
```

## Run the live demo

```bash
source .demo/.venv/bin/activate
bash .demo/demo-script.sh           # interactive — press <enter> between steps
# or
AUTO=1 bash .demo/demo-script.sh    # unattended — useful for dress rehearsal
```

## 10-min demo flow (cumulative)

| min | screen | command |
|---|---|---|
| 0:00–0:45 | terminal | `kubectl get nodes / get deploy -n cnpg-system` |
| 0:45–1:45 | terminal | `helm upgrade … -f values-dev.yaml -f .demo/k8s/values-demo.yaml` |
| 1:45–2:45 | terminal + browser | `.demo/monitoring/install_monitoring.sh` → open Grafana |
| 2:45–3:15 | terminal | port-forward 5432 → `psql -f .demo/data/01_schema.sql` |
| 3:15–4:30 | terminal | `python .demo/data/02_import_news.py` (2k AG-News, ~30 s) |
| 4:30–5:00 | terminal | `psql -f .demo/data/03_seed_graph.sql` |
| 5:00–6:30 | terminal | psql tour — BM25 + facets + vector + Cypher |
| 6:30–8:00 | terminal + image preview | `python .demo/queries/retrieve_and_plot.py "ai chip startup"` → 3 PNGs |
| 8:00–9:30 | browser | Grafana → CNPG dashboard: replication lag, qps, write spike from import |
| 9:30–10:00 | terminal | recap + repo link |

## Render the slides

```bash
npx @marp-team/marp-cli@latest .demo/slides.md -o /tmp/irdb.html  # one-shot
npx @marp-team/marp-cli@latest -s .demo/slides.md                  # live preview
npx @marp-team/marp-cli@latest .demo/slides.md --pdf -o /tmp/irdb.pdf
```

## Regenerate slide screenshots (Chainsaw e2e)

The slide deck's **Evidence appendix** (slides E01–E13) embeds PNGs from
`.demo/e2e/artifacts/`. Re-generate them with the Chainsaw test suite:

```bash
cd .demo/e2e
make install-deps        # one-time: chainsaw + freeze
make check               # verifies chainsaw, freeze, Chrome present
make e2e                 # runs the 10-step test → 13 PNGs in artifacts/
make open                # opens artifacts/gallery.html in browser
```

The Chainsaw test asserts real cluster state at every step (CNPG `Cluster`
readiness, `PodMonitor` discovery, row counts ≥ 1 900) and captures:

1. terminal output via `freeze` (charmbracelet) → `01–08.png`
2. matplotlib outputs copied from `queries/out/` → `09–11.png`
3. Grafana panels via headless Chrome → `12–13.png`
4. an HTML/MD `gallery` index linking them all

See [`e2e/README.md`](./e2e/README.md) for the full step list, asserts, and
how to add new captures.

## Backup plan if anything live fails

| Failure | Fallback |
|---|---|
| LM Studio down | `export EMBED_BASE_URL=http://localhost:11434/v1` (Ollama nomic-embed-text) |
| HuggingFace offline | use cached `~/.cache/huggingface/datasets/ag_news/` (datasets lib loads it) |
| Grafana sidecar slow | open `http://localhost:3000/d/cnpg/` directly after dashboard imports |
| kind cluster wedged | run the previous 5-min recorded variant (slide 18 video) |

## Speaker notes (delta vs the slide deck)

- **Slide 18 (Live demo agenda):** read the table top-to-bottom in one breath — sets the audience's expectation that you will hit Grafana visually, not just terminal.
- **During import (3:15–4:30):** narrate the pipeline — "HuggingFace → embed via LM Studio (no API key, no egress) → COPY into Postgres. Same database, same transaction, same backup."
- **During Python charts (6:30–8:00):** the latency chart's lesson is *"BM25 is fastest, vector is constant, hybrid pays a small tax, tri-modal pays a graph-join tax — but they answer different questions."* The overlap heatmap shows BM25 and vector disagree a lot (low Jaccard) — that's the whole reason hybrid wins on recall.
- **During Grafana (8:00–9:30):** point at the **replication lag** panel during the import — it stays near zero, which is the CNPG sync-replica promise in action.

## Source material (Knowy + verified web docs)

Same set as before (see git history); the new additions cited live in the deck:

- HuggingFace `ag_news` dataset card — <https://huggingface.co/datasets/ag_news>
- LM Studio OpenAI-compat endpoint — `/v1/embeddings` matches OpenAI's schema
- CloudNativePG Grafana dashboard 20417 — <https://grafana.com/grafana/dashboards/20417>
- kube-prometheus-stack Helm chart — <https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack>
- pgvector psycopg adapter — <https://github.com/pgvector/pgvector-python>
