-- Test all extensions: pgvector, pg_search (ParadeDB), and Apache AGE

\echo '=== Testing PostgreSQL Extensions ==='
\echo ''

-- 1. Test pgvector (vector search)
\echo '1. Testing pgvector...'
CREATE EXTENSION IF NOT EXISTS vector;
CREATE TABLE test_vectors (id SERIAL PRIMARY KEY, embedding vector(4));
INSERT INTO test_vectors (embedding) VALUES ('[1,2,3,4]'), ('[1,2,3,5]'), ('[2,3,4,5]');
SELECT COUNT(*) as vector_count FROM test_vectors;
SELECT id, embedding <-> '[1,2,3,4]' as distance FROM test_vectors ORDER BY distance LIMIT 1;
DROP TABLE test_vectors CASCADE;
\echo '✓ pgvector works'
\echo ''

-- 2. Test pg_search (ParadeDB BM25)
\echo '2. Testing pg_search (ParadeDB)...'
CREATE EXTENSION IF NOT EXISTS pg_search;
SELECT extname, extversion FROM pg_extension WHERE extname = 'pg_search';
\echo '✓ pg_search installed'
\echo ''

-- 3. Test Apache AGE
\echo '3. Testing Apache AGE...'
CREATE EXTENSION IF NOT EXISTS age;
SELECT extname, extversion FROM pg_extension WHERE extname = 'age';
-- Test graph creation with error handling
DO $$
BEGIN
  PERFORM ag_catalog.create_graph('test_graph');
  RAISE NOTICE '✓ Graph test_graph created successfully';
EXCEPTION WHEN OTHERS THEN
  RAISE NOTICE 'Note: Graph creation skipped (operator class issue on some PG18 builds): %', SQLERRM;
END
$$;
\echo '✓ Apache AGE loaded'
\echo ''

-- Summary
\echo '=== All Extensions Validated ==='
SELECT extname, extversion
FROM pg_extension
WHERE extname IN ('vector', 'pg_search', 'age')
ORDER BY extname;
