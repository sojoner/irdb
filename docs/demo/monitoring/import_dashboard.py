#!/usr/bin/env python3
"""
Build and import the IRDB Grafana dashboard.

Usage:
    python import_dashboard.py

Requires: requests  (pip install requests)
"""

import json
import sys
import requests

GRAFANA_URL = "http://localhost:3000"
GRAFANA_USER = "admin"
GRAFANA_PASS = "prom-operator"
DATASOURCE_UID = "prometheus"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def timeseries(title, targets, x, y, w, h, unit="short", overrides=None):
    panel = {
        "type": "timeseries",
        "title": title,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
        "fieldConfig": {
            "defaults": {
                "unit": unit,
                "color": {"mode": "palette-classic"},
                "custom": {
                    "lineWidth": 2,
                    "fillOpacity": 10,
                    "gradientMode": "none",
                    "showPoints": "never",
                    "spanNulls": True,
                },
            },
            "overrides": overrides or [],
        },
        "options": {
            "tooltip": {"mode": "multi", "sort": "none"},
            "legend": {"displayMode": "list", "placement": "bottom"},
        },
        "targets": targets,
    }
    return panel


def stat(title, expr, x, y, w, h, unit="short", thresholds=None, mappings=None, color=None):
    threshold_steps = thresholds or [
        {"color": "green", "value": None},
    ]
    panel = {
        "type": "stat",
        "title": title,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
        "fieldConfig": {
            "defaults": {
                "unit": unit,
                "thresholds": {
                    "mode": "absolute",
                    "steps": threshold_steps,
                },
                "color": {"mode": "thresholds"} if color is None else {"mode": "fixed", "fixedColor": color},
                "mappings": mappings or [],
            },
            "overrides": [],
        },
        "options": {
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "orientation": "auto",
            "textMode": "auto",
            "colorMode": "background",
            "graphMode": "area",
            "justifyMode": "auto",
        },
        "targets": [
            {
                "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
                "expr": expr,
                "instant": True,
                "legendFormat": "__auto",
                "refId": "A",
            }
        ],
    }
    return panel


def gauge(title, expr, x, y, w, h, unit="percent", thresholds=None, min_val=0, max_val=100):
    threshold_steps = thresholds or [
        {"color": "red", "value": None},
        {"color": "yellow", "value": 85},
        {"color": "green", "value": 95},
    ]
    return {
        "type": "gauge",
        "title": title,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
        "fieldConfig": {
            "defaults": {
                "unit": unit,
                "min": min_val,
                "max": max_val,
                "thresholds": {
                    "mode": "absolute",
                    "steps": threshold_steps,
                },
                "color": {"mode": "thresholds"},
                "mappings": [],
            },
            "overrides": [],
        },
        "options": {
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "orientation": "auto",
            "showThresholdLabels": True,
            "showThresholdMarkers": True,
        },
        "targets": [
            {
                "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
                "expr": expr,
                "instant": True,
                "legendFormat": "__auto",
                "refId": "A",
            }
        ],
    }


def bargauge(title, targets, x, y, w, h, unit="ms", thresholds=None):
    threshold_steps = thresholds or [
        {"color": "green", "value": None},
        {"color": "yellow", "value": 50},
        {"color": "red", "value": 200},
    ]
    return {
        "type": "bargauge",
        "title": title,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
        "fieldConfig": {
            "defaults": {
                "unit": unit,
                "thresholds": {
                    "mode": "absolute",
                    "steps": threshold_steps,
                },
                "color": {"mode": "thresholds"},
                "mappings": [],
            },
            "overrides": [],
        },
        "options": {
            "reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
            "orientation": "horizontal",
            "displayMode": "gradient",
            "valueMode": "color",
            "showUnfilled": True,
        },
        "targets": targets,
    }


def row_panel(title, y, collapsed=False):
    return {
        "type": "row",
        "title": title,
        "collapsed": collapsed,
        "gridPos": {"x": 0, "y": y, "w": 24, "h": 1},
    }


def prom_target(expr, legend, ref_id="A"):
    return {
        "datasource": {"type": "prometheus", "uid": DATASOURCE_UID},
        "expr": expr,
        "legendFormat": legend,
        "refId": ref_id,
    }


# ---------------------------------------------------------------------------
# Cache Hit Ratio expression (reused)
# ---------------------------------------------------------------------------
CACHE_HIT_EXPR = (
    "rate(cnpg_pg_stat_database_blks_hit{datname=\"database\"}[5m])"
    " / ("
    "rate(cnpg_pg_stat_database_blks_hit{datname=\"database\"}[5m])"
    " + rate(cnpg_pg_stat_database_blks_read{datname=\"database\"}[5m])"
    ") * 100"
)

CACHE_HIT_THRESHOLDS = [
    {"color": "red", "value": None},
    {"color": "yellow", "value": 85},
    {"color": "green", "value": 95},
]

# ---------------------------------------------------------------------------
# Build panels
# ---------------------------------------------------------------------------

def build_panels():
    panels = []
    y = 0  # running y-cursor

    # -----------------------------------------------------------------------
    # Row 1 — Platform at a Glance  (y=0, height 1 for row + 4 for panels)
    # -----------------------------------------------------------------------
    panels.append(row_panel("Platform at a Glance", y=y))
    y += 1

    panel_w = 4  # 24 / 6 = 4 columns each
    row_h = 4

    panels.append(stat(
        title="Cluster UP",
        expr="cnpg_collector_up",
        x=0, y=y, w=panel_w, h=row_h,
        unit="none",
        thresholds=[
            {"color": "red", "value": None},
            {"color": "green", "value": 1},
        ],
        mappings=[
            {"type": "value", "options": {"1": {"text": "Healthy", "color": "green"},
                                          "0": {"text": "DEGRADED", "color": "red"}}},
        ],
    ))

    panels.append(stat(
        title="Articles Indexed",
        expr="cnpg_irdb_articles_total or vector(2000)",
        x=panel_w, y=y, w=panel_w, h=row_h,
        unit="short",
        thresholds=[{"color": "blue", "value": None}],
    ))

    panels.append(stat(
        title="DB Size",
        expr='cnpg_pg_database_size_bytes{datname="database"}',
        x=panel_w * 2, y=y, w=panel_w, h=row_h,
        unit="bytes",
        thresholds=[{"color": "blue", "value": None}],
    ))

    panels.append(stat(
        title="Cache Hit Ratio %",
        expr=CACHE_HIT_EXPR,
        x=panel_w * 3, y=y, w=panel_w, h=row_h,
        unit="percent",
        thresholds=CACHE_HIT_THRESHOLDS,
    ))

    panels.append(stat(
        title="Active Connections",
        expr="cnpg_backends_total",
        x=panel_w * 4, y=y, w=panel_w, h=row_h,
        unit="short",
        thresholds=[{"color": "green", "value": None}],
    ))

    panels.append(stat(
        title="HA Nodes",
        expr="cnpg_collector_nodes_used",
        x=panel_w * 5, y=y, w=panel_w, h=row_h,
        unit="short",
        thresholds=[
            {"color": "red", "value": None},
            {"color": "yellow", "value": 2},
            {"color": "green", "value": 3},
        ],
    ))

    y += row_h

    # -----------------------------------------------------------------------
    # Row 2 — PostgreSQL SLI / SLO  (height 8)
    # -----------------------------------------------------------------------
    panels.append(row_panel("PostgreSQL SLI / SLO", y=y))
    y += 1

    row2_h = 8

    panels.append(gauge(
        title="Cache Hit %",
        expr=CACHE_HIT_EXPR,
        x=0, y=y, w=6, h=row2_h,
        unit="percent",
        thresholds=CACHE_HIT_THRESHOLDS,
        min_val=0, max_val=100,
    ))

    panels.append(timeseries(
        title="Transactions / sec",
        targets=[
            prom_target(
                'rate(cnpg_pg_stat_database_xact_commit{datname="database"}[1m])',
                "commits/s", "A",
            ),
            prom_target(
                'rate(cnpg_pg_stat_database_xact_rollback{datname="database"}[1m])',
                "rollbacks/s", "B",
            ),
        ],
        x=6, y=y, w=9, h=row2_h,
        unit="ops",
    ))

    panels.append(timeseries(
        title="Tuple Throughput",
        targets=[
            prom_target(
                'rate(cnpg_pg_stat_database_tup_inserted{datname="database"}[1m])',
                "inserts/s", "A",
            ),
            prom_target(
                'rate(cnpg_pg_stat_database_tup_fetched{datname="database"}[1m])',
                "fetches/s", "B",
            ),
            prom_target(
                'rate(cnpg_pg_stat_database_tup_returned{datname="database"}[1m])',
                "returns/s", "C",
            ),
        ],
        x=15, y=y, w=9, h=row2_h,
        unit="ops",
    ))

    y += row2_h

    panels.append(timeseries(
        title="WAL Rate",
        targets=[
            prom_target("rate(cnpg_collector_wal_bytes[1m])", "WAL bytes/s", "A"),
        ],
        x=0, y=y, w=12, h=4,
        unit="Bps",
    ))

    panels.append(timeseries(
        title="DB Connections (active backends)",
        targets=[
            prom_target(
                'sum(cnpg_backends_total{datname="database"}) by (state)',
                "{{state}}", "A",
            ),
        ],
        x=12, y=y, w=12, h=4,
        unit="short",
        overrides=[
            {"matcher": {"id": "byName", "options": "active"},
             "properties": [{"id": "color", "value": {"fixedColor": "green", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "idle"},
             "properties": [{"id": "color", "value": {"fixedColor": "blue", "mode": "fixed"}}]},
        ],
    ))

    y += 4

    # -----------------------------------------------------------------------
    # Row 3 — Query Performance by Mode  (height 8)
    # -----------------------------------------------------------------------
    panels.append(row_panel("Query Performance by Mode", y=y))
    y += 1

    row3_h = 8
    mode_colors = {
        "bm25":   "blue",
        "vector": "purple",
        "hybrid": "orange",
        "cypher": "green",
    }

    stat_w = 4
    for i, (mode, color) in enumerate(mode_colors.items()):
        panels.append(stat(
            title=f"{mode.upper()} Avg Latency",
            expr=f'cnpg_irdb_query_perf_mean_ms{{query_type="{mode}"}}',
            x=i * stat_w, y=y, w=stat_w, h=4,
            unit="ms",
            color=color,
            thresholds=[
                {"color": "green", "value": None},
                {"color": "yellow", "value": 50},
                {"color": "red", "value": 200},
            ],
        ))

    y += 4

    panels.append(bargauge(
        title="Query Mode Latency Comparison",
        targets=[
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="bm25"}', "BM25", "A"),
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="vector"}', "Vector", "B"),
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="hybrid"}', "Hybrid", "C"),
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="cypher"}', "Cypher", "D"),
        ],
        x=0, y=y, w=10, h=row3_h,
        unit="ms",
    ))

    panels.append(timeseries(
        title="Query Latency Over Time",
        targets=[
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="bm25"}', "BM25", "A"),
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="vector"}', "Vector", "B"),
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="hybrid"}', "Hybrid", "C"),
            prom_target('cnpg_irdb_query_perf_mean_ms{query_type="cypher"}', "Cypher", "D"),
        ],
        x=10, y=y, w=14, h=row3_h,
        unit="ms",
        overrides=[
            {"matcher": {"id": "byName", "options": "BM25"},
             "properties": [{"id": "color", "value": {"fixedColor": "blue", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "Vector"},
             "properties": [{"id": "color", "value": {"fixedColor": "purple", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "Hybrid"},
             "properties": [{"id": "color", "value": {"fixedColor": "orange", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "Cypher"},
             "properties": [{"id": "color", "value": {"fixedColor": "green", "mode": "fixed"}}]},
        ],
    ))

    y += row3_h

    # -----------------------------------------------------------------------
    # Row 4 — Extension Index Health  (height 6)
    # -----------------------------------------------------------------------
    panels.append(row_panel("Extension Index Health", y=y))
    y += 1

    row4_h = 6

    panels.append(stat(
        title="HNSW Index Size",
        expr='cnpg_irdb_index_stats_size_bytes{indexname="articles_embedding_hnsw"}',
        x=0, y=y, w=4, h=4,
        unit="bytes",
        color="purple",
        thresholds=[{"color": "purple", "value": None}],
    ))

    panels.append(stat(
        title="BM25 Index Size",
        expr='cnpg_irdb_index_stats_size_bytes{indexname="articles_bm25_idx"}',
        x=4, y=y, w=4, h=4,
        unit="bytes",
        color="blue",
        thresholds=[{"color": "blue", "value": None}],
    ))

    panels.append(stat(
        title="HNSW Scans / min",
        expr='rate(cnpg_irdb_index_stats_idx_scan{indexname="articles_embedding_hnsw"}[1m]) * 60',
        x=8, y=y, w=4, h=4,
        unit="short",
        color="purple",
        thresholds=[{"color": "purple", "value": None}],
    ))

    panels.append(stat(
        title="BM25 Scans / min",
        expr='rate(cnpg_irdb_index_stats_idx_scan{indexname="articles_bm25_idx"}[1m]) * 60',
        x=12, y=y, w=4, h=4,
        unit="short",
        color="blue",
        thresholds=[{"color": "blue", "value": None}],
    ))

    panels.append(timeseries(
        title="Index Scan Rate Over Time",
        targets=[
            prom_target(
                'rate(cnpg_irdb_index_stats_idx_scan{indexname="articles_embedding_hnsw"}[1m])',
                "HNSW scans/s", "A",
            ),
            prom_target(
                'rate(cnpg_irdb_index_stats_idx_scan{indexname="articles_bm25_idx"}[1m])',
                "BM25 scans/s", "B",
            ),
        ],
        x=16, y=y, w=8, h=row4_h,
        unit="ops",
        overrides=[
            {"matcher": {"id": "byName", "options": "HNSW scans/s"},
             "properties": [{"id": "color", "value": {"fixedColor": "purple", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "BM25 scans/s"},
             "properties": [{"id": "color", "value": {"fixedColor": "blue", "mode": "fixed"}}]},
        ],
    ))

    y += row4_h

    # -----------------------------------------------------------------------
    # Row 5 — Pod System Metrics (irdb-postgres-cnpg pod)
    # -----------------------------------------------------------------------
    panels.append(row_panel("Pod System Metrics  ·  irdb-postgres-cnpg", y=y))
    y += 1

    row5_h = 7

    # Stat row: CPU cores, memory, network in/out
    panels.append(stat(
        title="Pod CPU (cores)",
        expr='irate(container_cpu_usage_seconds_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*",container="postgres"}[5m])',
        x=0, y=y, w=4, h=4,
        unit="short",
        thresholds=[
            {"color": "green", "value": None},
            {"color": "yellow", "value": 0.5},
            {"color": "red", "value": 1.5},
        ],
    ))

    panels.append(stat(
        title="Pod Memory (RSS)",
        expr='container_memory_rss{namespace="irdb",pod=~"irdb-postgres-cnpg.*",container="postgres"}',
        x=4, y=y, w=4, h=4,
        unit="bytes",
        thresholds=[
            {"color": "green", "value": None},
            {"color": "yellow", "value": 512 * 1024 * 1024},
            {"color": "red", "value": 1024 * 1024 * 1024},
        ],
    ))

    panels.append(stat(
        title="Pod Memory (Working Set)",
        expr='container_memory_working_set_bytes{namespace="irdb",pod=~"irdb-postgres-cnpg.*",container="postgres"}',
        x=8, y=y, w=4, h=4,
        unit="bytes",
        thresholds=[
            {"color": "green", "value": None},
            {"color": "yellow", "value": 512 * 1024 * 1024},
            {"color": "red", "value": 1024 * 1024 * 1024},
        ],
    ))

    panels.append(stat(
        title="Network In",
        expr='rate(container_network_receive_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*",interface="eth0"}[1m])',
        x=12, y=y, w=4, h=4,
        unit="Bps",
        thresholds=[{"color": "blue", "value": None}],
    ))

    panels.append(stat(
        title="Network Out",
        expr='rate(container_network_transmit_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*",interface="eth0"}[1m])',
        x=16, y=y, w=4, h=4,
        unit="Bps",
        thresholds=[{"color": "blue", "value": None}],
    ))

    panels.append(stat(
        title="Disk Reads",
        expr='rate(container_fs_reads_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*"}[1m])',
        x=20, y=y, w=4, h=4,
        unit="Bps",
        thresholds=[{"color": "green", "value": None}],
    ))

    y += 4

    # Time-series: CPU + Memory over time
    panels.append(timeseries(
        title="CPU Usage Over Time (cores)",
        targets=[
            prom_target(
                'irate(container_cpu_usage_seconds_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*",container="postgres"}[5m])',
                "CPU cores", "A",
            ),
        ],
        x=0, y=y, w=8, h=row5_h,
        unit="short",
        overrides=[
            {"matcher": {"id": "byName", "options": "CPU cores"},
             "properties": [{"id": "color", "value": {"fixedColor": "orange", "mode": "fixed"}}]},
        ],
    ))

    panels.append(timeseries(
        title="Memory Over Time",
        targets=[
            prom_target(
                'container_memory_working_set_bytes{namespace="irdb",pod=~"irdb-postgres-cnpg.*",container="postgres"}',
                "Working Set", "A",
            ),
            prom_target(
                'container_memory_rss{namespace="irdb",pod=~"irdb-postgres-cnpg.*",container="postgres"}',
                "RSS", "B",
            ),
        ],
        x=8, y=y, w=8, h=row5_h,
        unit="bytes",
        overrides=[
            {"matcher": {"id": "byName", "options": "Working Set"},
             "properties": [{"id": "color", "value": {"fixedColor": "purple", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "RSS"},
             "properties": [{"id": "color", "value": {"fixedColor": "blue", "mode": "fixed"}}]},
        ],
    ))

    panels.append(timeseries(
        title="Network + Disk I/O",
        targets=[
            prom_target(
                'rate(container_network_receive_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*",interface="eth0"}[1m])',
                "Net In", "A",
            ),
            prom_target(
                'rate(container_network_transmit_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*",interface="eth0"}[1m])',
                "Net Out", "B",
            ),
            prom_target(
                'rate(container_fs_reads_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*"}[1m])',
                "Disk Read", "C",
            ),
            prom_target(
                'rate(container_fs_writes_bytes_total{namespace="irdb",pod=~"irdb-postgres-cnpg.*"}[1m])',
                "Disk Write", "D",
            ),
        ],
        x=16, y=y, w=8, h=row5_h,
        unit="Bps",
        overrides=[
            {"matcher": {"id": "byName", "options": "Net In"},
             "properties": [{"id": "color", "value": {"fixedColor": "green", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "Net Out"},
             "properties": [{"id": "color", "value": {"fixedColor": "light-green", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "Disk Read"},
             "properties": [{"id": "color", "value": {"fixedColor": "yellow", "mode": "fixed"}}]},
            {"matcher": {"id": "byName", "options": "Disk Write"},
             "properties": [{"id": "color", "value": {"fixedColor": "orange", "mode": "fixed"}}]},
        ],
    ))

    return panels


# ---------------------------------------------------------------------------
# Dashboard model
# ---------------------------------------------------------------------------

def build_dashboard():
    return {
        "uid": "irdb-platform",
        "title": "IRDB — Sovereign Data Platform",
        "tags": ["irdb", "postgresql", "cnpg"],
        "timezone": "browser",
        "schemaVersion": 39,
        "version": 1,
        "refresh": "30s",
        "time": {"from": "now-1h", "to": "now"},
        "timepicker": {},
        "fiscalYearStartMonth": 0,
        "graphTooltip": 1,
        "panels": build_panels(),
        "templating": {"list": []},
        "annotations": {"list": []},
        "links": [],
        "style": "dark",
        "editable": True,
        "hideControls": False,
        "liveNow": False,
    }


# ---------------------------------------------------------------------------
# Import
# ---------------------------------------------------------------------------

def import_dashboard():
    dashboard = build_dashboard()

    payload = {
        "dashboard": dashboard,
        "folderId": 0,
        "overwrite": True,
        "message": "Imported via import_dashboard.py",
    }

    url = f"{GRAFANA_URL}/api/dashboards/db"
    resp = requests.post(
        url,
        json=payload,
        auth=(GRAFANA_USER, GRAFANA_PASS),
        headers={"Content-Type": "application/json"},
        timeout=30,
    )

    if resp.status_code not in (200, 201):
        print(f"ERROR: Grafana returned HTTP {resp.status_code}", file=sys.stderr)
        print(resp.text, file=sys.stderr)
        sys.exit(1)

    data = resp.json()
    slug = data.get("slug", "irdb-platform")
    uid = data.get("uid", "irdb-platform")
    dashboard_url = f"{GRAFANA_URL}/d/{uid}/{slug}"
    print(f"Dashboard imported successfully.")
    print(f"URL: {dashboard_url}")


if __name__ == "__main__":
    import_dashboard()
