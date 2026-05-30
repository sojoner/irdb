# IRDB e2e — Chainsaw test suite + screenshot pipeline

Drives the full 10-minute demo as a Kyverno [Chainsaw](https://github.com/kyverno/chainsaw)
test, captures every step (terminal output + Grafana panels) as PNGs into
`artifacts/`, and builds a gallery the slide deck embeds.

## What it does

10 chainsaw steps with real `assert:` blocks (CNPG `Cluster.status.readyInstances`,
`PodMonitor` discovery, `news.articles` row count ≥ 1 900). Each step also writes
one or two PNG artefacts:

| Step | Captures | Asserts |
|---|---|---|
| 00 | `kubectl get nodes` + operator deploy | tooling present, LM Studio reachable |
| 01 | `helm` install + pods Ready | `Cluster.status.readyInstances` |
| 02 | `psql \dx` | extension set ⊇ {vector, pg_search, age, pg_trgm} |
| 03 | monitoring pods + `PodMonitor`s | CNPG PodMonitor exists |
| 04 | schema apply log | — |
| 05 | Python import log | `count(*) ≥ 1900` |
| 06 | graph seed log + counts | — |
| 07 | psql tour: BM25 + facets + vector + Cypher | — |
| 08 | Python retrieval log; copies in latency / overlap / graph PNGs | — |
| 09 | Grafana CNPG dashboard + overview (headless Chrome) | — |
| 10 | builds `gallery.md` + `gallery.html` | — |

13 PNGs land in `artifacts/`. The slide deck appendix walks through them.

## One-time install

```bash
cd .demo/e2e
make install-deps           # brew installs chainsaw + freeze
make check                  # verifies everything in PATH
```

Manual equivalents if Homebrew isn't available:

- Chainsaw: <https://kyverno.github.io/chainsaw/latest/install/>
- Freeze: `go install github.com/charmbracelet/freeze@latest`
- Chrome: must be at standard macOS path, or set `CHROME_BIN=/path/to/chrome`

## Pre-flight (NOT covered by the test)

```bash
cd ../..                                 # back to repo root
make build create-cluster install-operator retag-image load-image
python -m venv .demo/.venv && source .demo/.venv/bin/activate
pip install -r .demo/data/requirements.txt
# start LM Studio with text-embedding-nomic-embed-text-v1.5 on :1234
```

## Run

```bash
cd .demo/e2e
make e2e        # runs chainsaw + produces 13 PNGs in artifacts/
make open       # opens artifacts/gallery.html
```

Re-render the gallery only (e.g. after manually replacing a PNG):

```bash
make gallery
```

Full reset:

```bash
make clean
```

## Outputs

```
artifacts/
├── 00-prereqs.png
├── 01-deploy.png
├── 02-extensions.png
├── 03-monitoring.png
├── 04-schema.png
├── 05-import.png
├── 06-graph-seed.png
├── 07-psql-tour.png
├── 08-python-retrieval.png
├── 09-latency-chart.png       ← matplotlib (copied from .demo/queries/out/)
├── 10-overlap-chart.png       ← matplotlib
├── 11-graph-viz.png           ← networkx
├── 12-grafana-cnpg.png        ← chrome --headless
├── 13-grafana-overview.png
├── gallery.html
├── gallery.md                 ← imported by slides.md appendix
└── chainsaw-report.json       ← machine-readable test result
```

## How it fits the slide deck

`.demo/slides.md` ends with an **Evidence** appendix that uses Marp `![bg]`
backgrounds pointing at `./e2e/artifacts/*.png`. Re-rendering the deck after
`make e2e` automatically picks up the latest screenshots — there is no manual
copy-paste step.

## Tweaking the test

- **Add a step**: append under `spec.steps:` in
  `tests/irdb-demo/chainsaw-test.yaml`. Use `try.script.content:` for shell,
  `try.assert.resource:` for k8s resource matching.
- **Change capture style**: edit `freeze` flags in `scripts/capture.sh`
  (theme, padding, font, window chrome).
- **More Grafana panels**: add `grafana_screenshot.sh <name> "/d-solo/<uid>?panelId=<n>&from=now-15m"`
  calls to step 09.
- **Different dataset / embedding model**: override env in `lib.sh` (`DATABASE_URL`,
  `EMBED_BASE_URL`, `EMBED_MODEL`).

## Why Chainsaw specifically

The same script style could live in plain bash (and step 0 of `demo-script.sh`
already does that for the *live* talk). Chainsaw adds three things that matter
for evidence generation:

1. **Real k8s assertions** — `Cluster.status.readyInstances`, PodMonitor
   discovery, etc. against the live API, with `eventually:` semantics built in.
2. **Stable timeouts + retries** — each step has its own budget; CI-friendly.
3. **Machine-readable report** — `chainsaw-report.json` is a CI artefact you can
   diff across runs (latency regressions, new failures).

The live talk still uses `bash .demo/demo-script.sh` for interactive pacing; the
e2e suite is what you run *before* the talk to regenerate the slide screenshots
and prove the whole pipeline still works.
