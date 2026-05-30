-- IRDB demo — news schema for AG-News (HuggingFace).
-- Tri-modal: relational rows + BM25 + vector(768) + Apache AGE graph.
-- Embedding dim = 768 → matches LM Studio nomic-embed-text-v1.5.

\echo '== Creating news schema =='
CREATE SCHEMA IF NOT EXISTS news;

-- ─── Categories (AG-News labels: World / Sports / Business / Sci-Tech) ──────
CREATE TABLE IF NOT EXISTS news.categories (
    id    SMALLINT PRIMARY KEY,
    name  TEXT NOT NULL UNIQUE
);

INSERT INTO news.categories (id, name) VALUES
    (0, 'World'), (1, 'Sports'), (2, 'Business'), (3, 'Sci/Tech')
ON CONFLICT (id) DO NOTHING;

-- ─── Articles (one row per AG-News doc) ─────────────────────────────────────
CREATE TABLE IF NOT EXISTS news.articles (
    id           BIGSERIAL PRIMARY KEY,
    category_id  SMALLINT NOT NULL REFERENCES news.categories(id),
    title        TEXT NOT NULL,
    body         TEXT NOT NULL,
    entities     JSONB DEFAULT '[]'::jsonb,           -- ["AAPL", "London", ...]
    embedding    vector(768),                          -- nomic-embed-text-v1.5
    ingested_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ─── Indexes ────────────────────────────────────────────────────────────────
-- Vector ANN
CREATE INDEX IF NOT EXISTS articles_embedding_hnsw
    ON news.articles USING hnsw (embedding vector_cosine_ops);

-- Category filter
CREATE INDEX IF NOT EXISTS articles_category_idx ON news.articles (category_id);

-- BM25 (ParadeDB pg_search 0.20+ syntax)
-- Drop & recreate so re-runs are clean.
DROP INDEX IF EXISTS news.articles_bm25_idx;
CREATE INDEX articles_bm25_idx ON news.articles
USING bm25 (id, title, body, entities)
WITH (key_field = 'id');

\echo '✓ news schema + BM25 + HNSW ready'

-- ─── Apache AGE graph for knowledge relations ───────────────────────────────
LOAD 'age';
SET search_path = ag_catalog, "$user", public;

-- Recreate graph idempotently — drop_graph errors if missing, so guard it.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM ag_catalog.ag_graph WHERE name = 'news_graph') THEN
        PERFORM ag_catalog.drop_graph('news_graph', true);
    END IF;
END $$;

SELECT * FROM ag_catalog.create_graph('news_graph');

\echo '✓ news_graph created'
\echo ''
\echo 'Run next:'
\echo '  python .demo/data/02_import_news.py        # import + embed'
\echo '  psql -f .demo/data/03_seed_graph.sql        # build graph edges'
