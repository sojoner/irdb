# Demo — One Platform, Three Retrieval Capabilities

A 20-minute talk + optional live demo showing BM25, vector, and graph retrieval on a single PostgreSQL pod.

## Prerequisites

| tool | purpose |
| --- | --- |
| Docker + kind | local K8s cluster |
| kubectl + helm | cluster management |
| Python 3.12 | data import + query scripts |
| LM Studio (optional) | local `nomic-embed-text-v1.5` embeddings |

## Setup (~5 min)

```bash
make setup-all          # kind cluster + CNPG operator + DB pod + monitoring
kubectl port-forward -n irdb svc/irdb-postgres-cnpg-rw 5432:5432 &
kubectl port-forward -n monitoring svc/kps-grafana 3000:80 &

cd docs/demo
python -m venv .venv312 && source .venv312/bin/activate
pip install -r data/requirements.txt
```

## Load data

```bash
# schema + extensions
psql "$DATABASE_URL" -f data/01_schema.sql

# import 2 000 ag_news articles (needs LM Studio on :1234 for embeddings)
python data/02_import_news.py

# build knowledge graph
psql "$DATABASE_URL" -f data/03_seed_graph.sql
```

`DATABASE_URL` is auto-derived from the CNPG secret if not set (see `e2e/scripts/lib.sh`).

## Run retrieval queries

```bash
python queries/retrieve_and_plot.py   # BM25 · vector · hybrid · tri-modal + charts
```

Charts are written to `e2e/artifacts/` alongside freeze terminal screenshots.

## Slides

```bash
# compile to standalone HTML (all images base64-embedded)
cd demo
npx @marp-team/marp-cli slides-rag.md -o e2e/artifacts/irdb-slides-rag.html

python3 -c "
import re, base64, mimetypes, os
html=open('e2e/artifacts/irdb-slides-rag.html').read()
def embed(m):
    p=os.path.join('.', m.group(1))
    d=open(p,'rb').read()
    mt=mimetypes.guess_type(p)[0] or 'image/png'
    return f'url(&quot;data:{mt};base64,{base64.b64encode(d).decode()}&quot;)'
html=re.sub(r'url\(&quot;\./([^&]+)&quot;\)',embed,html)
open('e2e/artifacts/irdb-slides-rag-standalone.html','w').write(html)
"
```

## Grafana dashboards

| dashboard | what to show |
| --- | --- |
| CloudNativePG | replication lag, WAL, buffer hit ratio, backends |
| Kubernetes / Pods | CPU + memory for `irdb-postgres-cnpg-1` |

Login: `admin / prom-operator` at `http://localhost:3000`

## Teardown

```bash
make clean-all
```
