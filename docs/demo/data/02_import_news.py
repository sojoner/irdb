#!/usr/bin/env python3
"""
Import a sample of HuggingFace `ag_news` into news.articles, embedding each
document via an OpenAI-compatible local endpoint (LM Studio).

Defaults match the talk script — 2 000 docs, batch 32, nomic-embed-text-v1.5
(768 dims). Override with env vars.

Env:
  DATABASE_URL   postgres://postgres:custom_secure_password_123@localhost:5432/database
  EMBED_BASE_URL http://localhost:1234           (LM Studio OpenAI server)
  EMBED_MODEL    text-embedding-nomic-embed-text-v1.5
  N_DOCS         2000
  BATCH          32

Run:
  python -m venv .venv && source .venv/bin/activate
  pip install -r .demo/data/requirements.txt
  python .demo/data/02_import_news.py
"""
from __future__ import annotations
import json
import os
import re
import sys
import time
from typing import Iterable

import httpx
import psycopg
from datasets import load_dataset
from pgvector.psycopg import register_vector
from tqdm import tqdm

DB_URL     = os.getenv("DATABASE_URL", "postgres://postgres:custom_secure_password_123@localhost:5432/database")
EMBED_URL  = os.getenv("EMBED_BASE_URL", "http://localhost:1234").rstrip("/")
EMBED_MODEL= os.getenv("EMBED_MODEL", "text-embedding-nomic-embed-text-v1.5")
N_DOCS     = int(os.getenv("N_DOCS", "2000"))
BATCH      = int(os.getenv("BATCH", "32"))

CAP_RE = re.compile(r"\b([A-Z][a-zA-Z0-9]{2,}(?:\s+[A-Z][a-zA-Z0-9]{2,})*)\b")

def crude_entities(text: str, limit: int = 6) -> list[str]:
    """Cheap entity extraction — capitalised sequences, deduped, capped.
    Good enough for a demo; replace with GLiNER or spaCy for prod."""
    seen: dict[str, None] = {}
    for m in CAP_RE.findall(text):
        if m.lower() in {"the", "a", "an"}:
            continue
        seen.setdefault(m, None)
        if len(seen) >= limit:
            break
    return list(seen)

def embed_batch(client: httpx.Client, texts: list[str]) -> list[list[float]]:
    r = client.post(
        f"{EMBED_URL}/v1/embeddings",
        json={"model": EMBED_MODEL, "input": texts},
        timeout=120.0,
    )
    r.raise_for_status()
    data = r.json()["data"]
    return [row["embedding"] for row in data]

def chunked(seq: list, n: int) -> Iterable[list]:
    for i in range(0, len(seq), n):
        yield seq[i:i+n]

def main() -> int:
    print(f"→ loading ag_news (test split, first {N_DOCS} rows)…")
    ds = load_dataset("ag_news", split=f"test[:{N_DOCS}]")
    rows = [(int(r["label"]), r["text"]) for r in ds]

    with psycopg.connect(DB_URL, autocommit=False) as conn:
        register_vector(conn)
        with conn.cursor() as cur:
            cur.execute("TRUNCATE news.articles RESTART IDENTITY;")
        conn.commit()

        client = httpx.Client()
        # Probe the embedding server once — fail loud if LM Studio is down.
        try:
            probe = embed_batch(client, ["health check"])
            dim = len(probe[0])
            print(f"→ embedder OK at {EMBED_URL}  model={EMBED_MODEL}  dim={dim}")
            if dim != 768:
                print(f"✗ embedding dim={dim} but schema is vector(768). "
                      f"Edit 01_schema.sql or pick a 768-dim model.", file=sys.stderr)
                return 2
        except Exception as exc:
            print(f"✗ cannot reach {EMBED_URL}/v1/embeddings — is LM Studio running? ({exc})",
                  file=sys.stderr)
            return 1

        t0 = time.perf_counter()
        with conn.cursor() as cur:
            for batch in tqdm(list(chunked(rows, BATCH)), desc="embed+insert"):
                texts = [t for _, t in batch]
                vecs = embed_batch(client, texts)
                # Use one INSERT per batch with executemany — psycopg builds the
                # binary protocol for vector via the pgvector adapter.
                cur.executemany(
                    """
                    INSERT INTO news.articles (category_id, title, body, entities, embedding)
                    VALUES (%s, %s, %s, %s::jsonb, %s)
                    """,
                    [
                        (
                            cat,
                            # AG-News is one paragraph: first sentence ≈ headline
                            (txt.split(".", 1)[0] or txt)[:200].strip(),
                            txt,
                            json.dumps(crude_entities(txt)),
                            vec,
                        )
                        for (cat, txt), vec in zip(batch, vecs)
                    ],
                )
                conn.commit()

        elapsed = time.perf_counter() - t0
        with conn.cursor() as cur:
            cur.execute("SELECT count(*) FROM news.articles;")
            n = cur.fetchone()[0]

    print(f"\n✓ imported {n} articles in {elapsed:.1f}s  ({n/elapsed:.0f} docs/s end-to-end)")
    print(f"  next:  psql \"$DATABASE_URL\" -f .demo/data/03_seed_graph.sql")
    return 0

if __name__ == "__main__":
    sys.exit(main())
