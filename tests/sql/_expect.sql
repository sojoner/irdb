-- Tiny assertion helper, prepended to the other test files by upgrade.mk.
-- Every check runs and is reported; report() makes psql exit non-zero if any failed.
\set ON_ERROR_STOP on
\set QUIET on
\pset pager off
\pset footer off
\pset tuples_only on
\pset format unaligned
SET client_min_messages = warning;

CREATE TEMP TABLE expect_result (n serial, ok boolean, name text, got text, want text);

-- Run p_sql and compare its first column with p_want. Without p_want the statement only has to succeed.
CREATE FUNCTION pg_temp.expect(p_name text, p_sql text, p_want text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $fn$
DECLARE
    v_got text;
BEGIN
    BEGIN
        IF p_want IS NULL THEN
            EXECUTE p_sql;
        ELSE
            EXECUTE p_sql INTO v_got;
        END IF;
    EXCEPTION WHEN OTHERS THEN
        v_got := 'ERROR: ' || SQLERRM;
    END;
    INSERT INTO expect_result (ok, name, got, want)
    VALUES (v_got IS NOT DISTINCT FROM p_want, p_name, v_got, p_want);
END $fn$;

-- The plan of a query as one string, to check that an index is really used.
CREATE FUNCTION pg_temp.plan(p_sql text) RETURNS text
LANGUAGE plpgsql AS $fn$
DECLARE
    v_line text;
    v_plan text := '';
BEGIN
    FOR v_line IN EXECUTE 'EXPLAIN ' || p_sql LOOP
        v_plan := v_plan || v_line || E'\n';
    END LOOP;
    RETURN v_plan;
END $fn$;

CREATE FUNCTION pg_temp.report() RETURNS SETOF text
LANGUAGE sql AS $fn$
    SELECT CASE WHEN ok THEN 'ok    ' || name
                ELSE format('FAIL  %s: got [%s], want [%s]', name, got, coalesce(want, 'no error')) END
    FROM expect_result ORDER BY n
$fn$;

CREATE FUNCTION pg_temp.verdict() RETURNS text
LANGUAGE plpgsql AS $fn$
DECLARE
    v_failed int := (SELECT count(*) FROM expect_result WHERE NOT ok);
    v_total  int := (SELECT count(*) FROM expect_result);
BEGIN
    IF v_failed > 0 OR v_total = 0 THEN
        RAISE EXCEPTION '% of % checks failed', v_failed, v_total;
    END IF;
    RETURN format('all %s checks passed', v_total);
END $fn$;

-- Only the report is worth reading; the tests switch output back on with \o before it.
\o /dev/null
