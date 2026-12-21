-- The new image on a volume written by the released image: update the extensions, then use the old data.
SELECT pg_temp.expect('update vector', 'ALTER EXTENSION vector UPDATE');
SELECT pg_temp.expect('update pg_search', 'ALTER EXTENSION pg_search UPDATE');
SELECT pg_temp.expect('update age', 'ALTER EXTENSION age UPDATE');
SELECT pg_temp.expect('pgvector version', $$SELECT extversion FROM pg_extension WHERE extname = 'vector'$$, :'vector');
SELECT pg_temp.expect('pg_search version', $$SELECT extversion FROM pg_extension WHERE extname = 'pg_search'$$, :'search');
SELECT pg_temp.expect('AGE version', $$SELECT extversion FROM pg_extension WHERE extname = 'age'$$, :'age');

-- If these fail and pass after REINDEX, the release needs a REINDEX note for users.
SELECT pg_temp.expect('old bm25 index still answers', $$SELECT count(*) FROM upgrade_docs WHERE body ||| 'needle'$$, '10');
INSERT INTO upgrade_docs VALUES (1001, 'rare needle 1001', '[1001,0,1]');
SELECT pg_temp.expect('old bm25 index takes writes', $$SELECT count(*) FROM upgrade_docs WHERE body ||| 'needle'$$, '11');
SET enable_seqscan = off;
SELECT pg_temp.expect('old hnsw index is used',
    $$SELECT pg_temp.plan($q$SELECT id FROM upgrade_docs ORDER BY embedding <-> '[500,500,1]' LIMIT 1$q$) ~ 'upgrade_hnsw'$$, 'true');
SELECT pg_temp.expect('old hnsw index still answers',
    $$SELECT id FROM upgrade_docs ORDER BY embedding <-> '[500,500,1]' LIMIT 1$$, '500');
RESET enable_seqscan;

SELECT pg_temp.expect('age library loads', $$LOAD 'age'$$);
SET search_path = public, ag_catalog;
SELECT pg_temp.expect('old graph still answers',
    $$SELECT name::text FROM cypher('upgrade_graph', $c$ MATCH (:Doc {name: 'a'})-[:LINKS]->(b:Doc) RETURN b.name $c$) AS (name agtype)$$, 'b');

\o
SELECT pg_temp.report();
SELECT pg_temp.verdict();
