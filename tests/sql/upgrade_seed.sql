-- Data written by the released image, read back by the new one (see upgrade_verify.sql).
CREATE TABLE upgrade_docs (id int PRIMARY KEY, body text, embedding vector(3));
INSERT INTO upgrade_docs
SELECT i, CASE WHEN i % 100 = 0 THEN 'rare needle ' ELSE 'plain hay ' END || i, ARRAY[i, 1000 - i, 1]::vector
FROM generate_series(1, 1000) i;
CREATE INDEX upgrade_bm25 ON upgrade_docs USING bm25 (id, body) WITH (key_field = 'id');
CREATE INDEX upgrade_hnsw ON upgrade_docs USING hnsw (embedding vector_l2_ops);

LOAD 'age';
SET search_path = public, ag_catalog;
SELECT create_graph('upgrade_graph') IS NOT NULL;
SELECT count(*) FROM cypher('upgrade_graph', $c$ CREATE (a:Doc {name: 'a'})-[r:LINKS]->(b:Doc {name: 'b'}) RETURN r $c$) AS (r agtype);
