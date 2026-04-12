-- docker-entrypoint-initdb.d/04-age-setup.sql
-- Apache AGE Extension Setup
-- Initializes Apache AGE graph database extension

\echo 'Setting up Apache AGE (A Graph Extension)...'

-- Create AGE extension
CREATE EXTENSION IF NOT EXISTS age;
\echo '✓ age extension created'

-- Create schema for graph data
CREATE SCHEMA IF NOT EXISTS agens;
\echo '✓ agens schema created'

-- Grant permissions on schema to postgres user (superuser)
GRANT USAGE ON SCHEMA agens TO postgres;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA agens TO postgres;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA agens TO postgres;
ALTER DEFAULT PRIVILEGES IN SCHEMA agens GRANT ALL ON TABLES TO postgres;
ALTER DEFAULT PRIVILEGES IN SCHEMA agens GRANT ALL ON SEQUENCES TO postgres;
\echo '✓ Permissions granted to postgres user'

-- Grant permissions to app user
GRANT USAGE ON SCHEMA agens TO app;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA agens TO app;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA agens TO app;
ALTER DEFAULT PRIVILEGES IN SCHEMA agens GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app;
ALTER DEFAULT PRIVILEGES IN SCHEMA agens GRANT ALL ON SEQUENCES TO app;
\echo '✓ Permissions granted to app user'

-- Note: Graph creation skipped on PG18 due to operator class compatibility issue
-- Graphs can be created on-demand with: SELECT * FROM ag_catalog.create_graph('graph_name');
\echo '⚠ Graph creation skipped (PG18 compatibility - create graphs on-demand as needed)'

\echo ''
\echo '✓ Apache AGE setup complete!'
\echo ''
\echo 'Available Graphs:'
SELECT * FROM ag_catalog.ag_graph;

\echo ''
\echo 'Extension Status:'
SELECT extname, extversion FROM pg_extension WHERE extname = 'age';
