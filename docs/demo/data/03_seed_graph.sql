-- Build the AGE knowledge graph from news.articles + news.categories.
-- Run AFTER 02_import_news.py.
--
-- Edges:
--   (:Article {id})-[:IN_CATEGORY]->(:Category {name})
--   (:Article {id})-[:MENTIONS]   ->(:Entity {name})
--   (:Article {id})-[:CO_MENTION] ->(:Article {id})   -- via shared entities (derived)

LOAD 'age';
SET search_path = ag_catalog, "$user", public;

\echo '== Seeding news_graph =='

-- ─── 1. Category nodes ──────────────────────────────────────────────────────
SELECT * FROM cypher('news_graph', $$
  MERGE (:Category {name: 'World'})
  MERGE (:Category {name: 'Sports'})
  MERGE (:Category {name: 'Business'})
  MERGE (:Category {name: 'Sci/Tech'})
$$) AS (v agtype);

-- ─── 2. Article nodes + IN_CATEGORY edges ───────────────────────────────────
-- AGE doesn't take SQL parameters inside cypher() directly, so we generate
-- one MERGE per row using format() and execute in a DO block.
DO $do$
DECLARE
    r RECORD;
    stmt TEXT;
BEGIN
    FOR r IN
        SELECT a.id, c.name AS cat
        FROM news.articles a JOIN news.categories c ON c.id = a.category_id
    LOOP
        stmt := format($f$
            SELECT * FROM cypher('news_graph', $$
              MERGE (a:Article {id: %s})
              WITH a
              MATCH (c:Category {name: '%s'})
              MERGE (a)-[:IN_CATEGORY]->(c)
            $$) AS (v agtype);
        $f$, r.id, replace(r.cat, '''', ''''''));
        EXECUTE stmt;
    END LOOP;
END
$do$;

\echo '✓ Article + IN_CATEGORY edges built'

-- ─── 3. Entity nodes + MENTIONS edges ───────────────────────────────────────
-- entities column is JSONB array of strings (filled by importer).
DO $do$
DECLARE
    r RECORD;
    e TEXT;
    stmt TEXT;
BEGIN
    FOR r IN
        SELECT id, entities FROM news.articles
        WHERE jsonb_typeof(entities) = 'array' AND jsonb_array_length(entities) > 0
    LOOP
        FOR e IN SELECT jsonb_array_elements_text(r.entities) LOOP
            stmt := format($f$
                SELECT * FROM cypher('news_graph', $$
                  MERGE (e:Entity {name: '%s'})
                  WITH e
                  MATCH (a:Article {id: %s})
                  MERGE (a)-[:MENTIONS]->(e)
                $$) AS (v agtype);
            $f$, replace(e, '''', ''''''), r.id);
            EXECUTE stmt;
        END LOOP;
    END LOOP;
END
$do$;

\echo '✓ Entity + MENTIONS edges built'

-- ─── 4. Quick sanity counts ─────────────────────────────────────────────────
SELECT 'articles' AS label, count(*) FROM cypher('news_graph',
       $$ MATCH (a:Article) RETURN a $$) AS (a agtype)
UNION ALL
SELECT 'categories', count(*) FROM cypher('news_graph',
       $$ MATCH (c:Category) RETURN c $$) AS (c agtype)
UNION ALL
SELECT 'entities', count(*) FROM cypher('news_graph',
       $$ MATCH (e:Entity) RETURN e $$) AS (e agtype)
UNION ALL
SELECT 'mentions', count(*) FROM cypher('news_graph',
       $$ MATCH ()-[r:MENTIONS]->() RETURN r $$) AS (r agtype);
