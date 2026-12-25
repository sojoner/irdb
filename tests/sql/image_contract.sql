-- What every released sojoner/database image must do, on amd64 and on arm64.
-- Run with: make -f .claude/skills/upgrade-image/upgrade.mk test
-- Expected versions (:pg, :vector, :search, :age, :clust) come from the Dockerfile ARGs, :machine from the platform.

-- ---- Versions and platform ----
SELECT pg_temp.expect('PostgreSQL version', $$SELECT split_part(current_setting('server_version'), ' ', 1)$$, :'pg');
SELECT pg_temp.expect('pgvector version (pinned as PGVECTOR_VERSION)', $$SELECT extversion FROM pg_extension WHERE extname = 'vector'$$, :'vector');
SELECT pg_temp.expect('pg_search version', $$SELECT extversion FROM pg_extension WHERE extname = 'pg_search'$$, :'search');
SELECT pg_temp.expect('AGE version', $$SELECT extversion FROM pg_extension WHERE extname = 'age'$$, :'age');
SELECT pg_temp.expect('pg_major_clust version', $$SELECT extversion FROM pg_extension WHERE extname = 'pg_major_clust'$$, :'clust');
SELECT pg_temp.expect('server is built for ' || :'machine', format('SELECT version() ~ %L', :'machine'), 'true');

-- ---- Shipped configuration ----
SELECT pg_temp.expect('our postgresql.conf is active', $$SELECT current_setting('config_file')$$, '/etc/postgresql/postgresql.conf');
SELECT pg_temp.expect('pg_search is preloaded', $$SELECT current_setting('shared_preload_libraries') ~ 'pg_search'$$, 'true');
SELECT pg_temp.expect('helper extensions installed',
    $$SELECT string_agg(extname, ',' ORDER BY extname) FROM pg_extension WHERE extname IN ('pg_trgm', 'btree_gin', 'pg_stat_statements')$$,
    'btree_gin,pg_stat_statements,pg_trgm');
SELECT pg_temp.expect('init scripts created ai_data', $$SELECT count(*) > 0 FROM ai_data.documents$$, 'true');

-- ---- Fixture ----
DROP TABLE IF EXISTS contract_docs;
CREATE TABLE contract_docs (id int PRIMARY KEY, body text, rating int, embedding vector(3));
INSERT INTO contract_docs VALUES
    (1, 'postgres vector search with postgres indexes', 5, '[1,0,0]'),
    (2, 'full text search and ranking',                 4, '[0,1,0]'),
    (3, 'mechanical keyboard with switches',            3, '[0,0,1]'),
    (4, 'keyboard for mechanical engineers',            2, '[1,1,0]'),
    (5, 'postgres graph queries',                       1, '[0.9,0.1,0]');

-- ---- pgvector ----
SELECT pg_temp.expect('vector: exact nearest neighbours',
    $$SELECT string_agg(id::text, ',') FROM (SELECT id FROM contract_docs ORDER BY embedding <-> '[1,0,0]' LIMIT 2) s$$, '1,5');
SELECT pg_temp.expect('vector: build hnsw index', $$CREATE INDEX contract_hnsw ON contract_docs USING hnsw (embedding vector_cosine_ops)$$);
SELECT pg_temp.expect('vector: build ivfflat index', $$CREATE INDEX contract_ivf ON contract_docs USING ivfflat (embedding vector_l2_ops) WITH (lists = 1)$$);
SET enable_seqscan = off;
SELECT pg_temp.expect('vector: hnsw index is used',
    $$SELECT pg_temp.plan($q$SELECT id FROM contract_docs ORDER BY embedding <=> '[1,0,0]' LIMIT 2$q$) ~ 'contract_hnsw'$$, 'true');
SELECT pg_temp.expect('vector: hnsw result',
    $$SELECT string_agg(id::text, ',') FROM (SELECT id FROM contract_docs ORDER BY embedding <=> '[1,0,0]' LIMIT 2) s$$, '1,5');
SELECT pg_temp.expect('vector: ivfflat result',
    $$SELECT string_agg(id::text, ',') FROM (SELECT id FROM contract_docs ORDER BY embedding <-> '[1,0,0]' LIMIT 2) s$$, '1,5');
SELECT pg_temp.expect('vector: iterative hnsw scans are on by default', $$SELECT current_setting('hnsw.iterative_scan') <> 'off'$$, 'true');
RESET enable_seqscan;
SELECT pg_temp.expect('vector: halfvec cast', $$SELECT '[1,2,3]'::vector::halfvec(3)::text$$, '[1,2,3]');

-- ---- pg_search ----
SELECT pg_temp.expect('bm25: build index',
    $$CREATE INDEX contract_bm25 ON contract_docs USING bm25 (id, body, rating) WITH (key_field = 'id')$$);
SELECT pg_temp.expect('bm25: ||| matches any term',
    $$SELECT array_to_string(ARRAY(SELECT id FROM contract_docs WHERE body ||| 'ranking graph' ORDER BY id), ',')$$, '2,5');
SELECT pg_temp.expect('bm25: &&& matches all terms',
    $$SELECT array_to_string(ARRAY(SELECT id FROM contract_docs WHERE body &&& 'keyboard mechanical' ORDER BY id), ',')$$, '3,4');
SELECT pg_temp.expect('bm25: ### matches the phrase',
    $$SELECT array_to_string(ARRAY(SELECT id FROM contract_docs WHERE body ### 'mechanical keyboard' ORDER BY id), ',')$$, '3');
SELECT pg_temp.expect('bm25: @@@ with paradedb.phrase',
    $$SELECT array_to_string(ARRAY(SELECT id FROM contract_docs WHERE contract_docs @@@ paradedb.phrase('body', ARRAY['mechanical', 'keyboard']) ORDER BY id), ',')$$, '3');
SELECT pg_temp.expect('bm25: pdb.score ranks the best match first',
    $$SELECT id FROM contract_docs WHERE body ||| 'postgres' ORDER BY pdb.score(id) DESC LIMIT 1$$, '1');
SELECT pg_temp.expect('bm25: combines with a filter',
    $$SELECT array_to_string(ARRAY(SELECT id FROM contract_docs WHERE body ||| 'postgres' AND rating >= 2 ORDER BY id), ',')$$, '1');
SELECT pg_temp.expect('bm25: new rows are searchable',
    $$WITH i AS (INSERT INTO contract_docs VALUES (6, 'zebra crossing', 1, '[0,0,2]') RETURNING id) SELECT id FROM i$$, '6');
SELECT pg_temp.expect('bm25: finds the new row',
    $$SELECT id FROM contract_docs WHERE body ||| 'zebra'$$, '6');

-- ---- Hybrid ----
SELECT pg_temp.expect('hybrid: bm25 and vector ranks fuse in one query', $$
    WITH t AS (SELECT id, row_number() OVER (ORDER BY s DESC) r FROM (SELECT id, pdb.score(id) s FROM contract_docs WHERE body ||| 'postgres') x),
         v AS (SELECT id, row_number() OVER (ORDER BY d) r FROM (SELECT id, embedding <=> '[1,0,0]' d FROM contract_docs ORDER BY 2 LIMIT 3) y)
    SELECT id FROM t FULL JOIN v USING (id) ORDER BY coalesce(1.0 / (60 + t.r), 0) + coalesce(1.0 / (60 + v.r), 0) DESC LIMIT 1$$, '1');
SELECT pg_temp.expect('hybrid: ai_data.hybrid_search runs',
    $$SELECT count(*) >= 0 FROM ai_data.hybrid_search('postgres', ai_data.generate_random_vector(1536), 0.5, 5)$$, 'true');
SELECT pg_temp.expect('hybrid: hybrid_search finds a document by its own embedding',
    $$SELECT h.id FROM ai_data.documents d, ai_data.hybrid_search('zzz', d.embedding, 0.99, 5) h WHERE d.id = 1 ORDER BY h.vector_similarity DESC LIMIT 1$$, '1');
SELECT pg_temp.expect('hybrid: hybrid_search filters distance outside the index scan',
    $$SELECT prosrc ~ 'nearest AS MATERIALIZED' FROM pg_proc WHERE oid = 'ai_data.hybrid_search'::regproc$$, 'true');

-- ---- pg_major_clust ----
SELECT pg_temp.expect('majorclust: groups similar rows', $$
    SELECT string_agg((m).cluster_id::text, ',' ORDER BY id) FROM (
        SELECT id, majorclust(e) OVER (ORDER BY id) AS m
        FROM (VALUES (1, '[1,0,0]'::vector), (2, '[0.9,0.1,0]'), (3, '[0,0,1]'), (4, '[0,0.1,0.9]')) t(id, e)) c$$, '1,1,2,2');
SELECT pg_temp.expect('majorclust: clusters the rows of a bm25 search', $$
    SELECT count((m).cluster_id) FROM (
        SELECT majorclust(embedding) OVER (ORDER BY id) AS m
        FROM (SELECT id, embedding FROM contract_docs WHERE body ||| 'postgres keyboard') hits) c$$, '4');

-- From 1000 rows on, majorclust uses threads inside the backend.
CREATE TABLE contract_many AS
    SELECT i AS id, ARRAY[cos(i % 7), sin(i % 7), (i % 13) * 0.01]::vector AS embedding FROM generate_series(1, 1500) i;
CREATE FUNCTION pg_temp.clusters(p_threads text) RETURNS text LANGUAGE plpgsql AS $fn$
BEGIN
    PERFORM set_config('majorclust.threads', p_threads, true);
    RETURN (SELECT md5(string_agg(m::text, ';' ORDER BY id))
            FROM (SELECT id, majorclust(embedding) OVER (ORDER BY id) AS m FROM contract_many) c);
END $fn$;
SELECT pg_temp.expect('majorclust: the result does not depend on the threads',
    $$SELECT pg_temp.clusters('1') = pg_temp.clusters('4')$$, 'true');

-- ---- Apache AGE ----
SELECT pg_temp.expect('age: library loads', $$LOAD 'age'$$);
SET search_path = public, ag_catalog;
SELECT pg_temp.expect('age: create graph', $$SELECT ag_catalog.create_graph('contract_graph') IS NOT NULL$$, 'true');
SELECT pg_temp.expect('age: create nodes and edge', $$
    SELECT count(*) FROM cypher('contract_graph', $c$
        CREATE (a:Doc {name: 'a'})-[r:LINKS]->(b:Doc {name: 'b'}) RETURN r $c$) AS (r agtype)$$, '1');
SELECT pg_temp.expect('age: match along the edge', $$
    SELECT name::text FROM cypher('contract_graph', $c$
        MATCH (:Doc {name: 'a'})-[:LINKS]->(b:Doc) RETURN b.name $c$) AS (name agtype)$$, 'b');

\o
SELECT pg_temp.report();
SELECT pg_temp.verdict();
