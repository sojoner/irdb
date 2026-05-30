#!/usr/bin/env python3
"""
IRDB retrieval comparison: BM25 · Vector · Hybrid · Tri-modal
Produces colored terminal output + matplotlib charts.
"""
import os, sys, time, textwrap
import numpy as np
import psycopg
from psycopg.rows import dict_row
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import matplotlib.patches as mpatches

# ── config ────────────────────────────────────────────────────────────────────
DB_URL      = os.environ.get("DATABASE_URL",
              "postgres://postgres:custom_secure_password_123@localhost:5432/database")
EMBED_URL   = os.environ.get("EMBED_BASE_URL", "http://localhost:1234")
EMBED_MODEL = os.environ.get("EMBED_MODEL", "text-embedding-nomic-embed-text-v1.5")
QUERY       = sys.argv[1] if len(sys.argv) > 1 else "ai chip startup raises funding"
TOP_K       = 10
N_RUNS      = 15
OUT         = os.path.join(os.path.dirname(__file__), "out")
os.makedirs(OUT, exist_ok=True)

# ── ANSI palette ──────────────────────────────────────────────────────────────
R   = "\033[0m"
B   = "\033[1m"
C   = "\033[36m"
Y   = "\033[33m"
G   = "\033[32m"
P   = "\033[35m"
BL  = "\033[34m"
DIM = "\033[2m"

MODE_COLOR = {"BM25": BL, "Vector": P, "Hybrid": Y, "Tri-modal": G}

# ── embedding ─────────────────────────────────────────────────────────────────
def embed(text: str) -> list[float]:
    import urllib.request, json
    body = json.dumps({"model": EMBED_MODEL, "input": text}).encode()
    req  = urllib.request.Request(
        f"{EMBED_URL}/v1/embeddings",
        data=body, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read())["data"][0]["embedding"]

# ── retrieval functions ───────────────────────────────────────────────────────
def run_bm25(cur, q):
    cur.execute("""
        SELECT id, paradedb.score(id) AS score, left(title,72) AS title
        FROM news.articles
        WHERE title @@@ %s OR body @@@ %s
        ORDER BY score DESC LIMIT %s
    """, (q, q, TOP_K))
    return cur.fetchall()

def run_vector(cur, qv):
    cur.execute("""
        SELECT id,
               round((1 - (embedding <=> %s::vector))::numeric, 4) AS score,
               left(title,72) AS title
        FROM news.articles
        ORDER BY embedding <=> %s::vector
        LIMIT %s
    """, (qv.tolist(), qv.tolist(), TOP_K))
    return cur.fetchall()

def run_hybrid(cur, q, qv, alpha=0.3):
    cur.execute("""
        WITH bm AS (
            SELECT id, paradedb.score(id) AS bm25
            FROM news.articles
            WHERE title @@@ %s OR body @@@ %s
            ORDER BY bm25 DESC LIMIT %s
        ),
        vec AS (
            SELECT id, 1 - (embedding <=> %s::vector) AS cos
            FROM news.articles ORDER BY embedding <=> %s::vector LIMIT %s
        ),
        ids AS (SELECT id FROM bm UNION SELECT id FROM vec)
        SELECT ids.id,
               round((%s * coalesce(bm.bm25,0) + (1-%s) * coalesce(vec.cos,0))::numeric, 4) AS score,
               left(a.title,72) AS title
        FROM ids
        JOIN news.articles a USING(id)
        LEFT JOIN bm USING(id)
        LEFT JOIN vec USING(id)
        ORDER BY score DESC LIMIT %s
    """, (q, q, TOP_K, qv.tolist(), qv.tolist(), TOP_K,
          alpha, alpha, TOP_K))
    return cur.fetchall()

def run_trimodal(cur, q, qv):
    cur.execute("""
        SELECT c.name, count(*) AS n
        FROM news.articles a
        JOIN news.categories c ON c.id = a.category_id
        WHERE a.title @@@ %s OR a.body @@@ %s
        GROUP BY c.name ORDER BY 2 DESC LIMIT 1
    """, (q, q))
    row = cur.fetchone()
    cat = row["name"] if row else "Sci/Tech"
    # AGE Cypher cannot use SQL parameters — embed category as literal
    cat_safe = cat.replace("'", "''")
    cypher = f"MATCH (a:Article)-[:IN_CATEGORY]->(c:Category {{name: '{cat_safe}'}}) RETURN a.id AS aid"
    cur.execute(f"""
        WITH allowed AS (
            SELECT aid::bigint AS id
            FROM cypher('news_graph', $cy${cypher}$cy$) AS (aid agtype)
        ),
        bm AS (
            SELECT id, paradedb.score(id) AS bm25
            FROM news.articles
            WHERE title @@@ %s OR body @@@ %s
            ORDER BY bm25 DESC LIMIT %s
        ),
        vec AS (
            SELECT id, 1 - (embedding <=> %s::vector) AS cos
            FROM news.articles ORDER BY embedding <=> %s::vector LIMIT %s
        ),
        ids AS (SELECT id FROM bm UNION SELECT id FROM vec)
        SELECT ids.id,
               round((0.3 * coalesce(bm.bm25,0) + 0.7 * coalesce(vec.cos,0))::numeric, 4) AS score,
               left(a.title,72) AS title
        FROM ids
        JOIN allowed USING(id)
        JOIN news.articles a USING(id)
        LEFT JOIN bm USING(id)
        LEFT JOIN vec USING(id)
        ORDER BY score DESC LIMIT %s
    """, (q, q, TOP_K, qv.tolist(), qv.tolist(), TOP_K, TOP_K))
    return cur.fetchall(), cat

# ── timing harness ────────────────────────────────────────────────────────────
def timed(fn, *args):
    times, rows = [], None
    for _ in range(N_RUNS):
        t0   = time.perf_counter()
        rows = fn(*args)
        times.append((time.perf_counter() - t0) * 1000)
    return rows, times, float(np.percentile(times, 50))

# ── terminal rendering ────────────────────────────────────────────────────────
def bar(val, ref, width=30, color=BL):
    filled = max(1, round(val / ref * width))
    return f"{color}{'█' * filled}{DIM}{'░' * (width - filled)}{R}"

def score_color(s, hi, lo):
    if s >= hi: return G
    if s >= lo: return Y
    return DIM

def hline(w=88): print(f"{DIM}{'─' * w}{R}")

def section(title, color=C):
    print(f"\n{color}{B}  ╔{'═' * (len(title) + 2)}╗{R}")
    print(f"{color}{B}  ║ {title} ║{R}")
    print(f"{color}{B}  ╚{'═' * (len(title) + 2)}╝{R}")

def print_results(label, rows, color, n=5):
    hi = float(rows[0]["score"]) if rows else 1.0
    lo = hi * 0.5
    print(f"\n  {color}{B}── {label} top-{n} ──{R}")
    print(f"  {DIM}  id   score      title{R}")
    hline(72)
    for r in rows[:n]:
        s   = float(r["score"])
        sc  = score_color(s, lo + (hi-lo)*0.7, lo + (hi-lo)*0.3)
        ttl = textwrap.shorten(r["title"], width=54, placeholder="…")
        print(f"  {color}{r['id']:>5}{R}  {sc}{s:>8.4f}{R}  {ttl}")

def print_latency_bars(latencies):
    section("LATENCY  BM25 · Vector · Hybrid · Tri-modal", C)
    ref = max(latencies.values())
    print()
    for mode, p50 in latencies.items():
        col = MODE_COLOR[mode]
        b   = bar(p50, ref, width=34, color=col)
        print(f"  {col}{B}{mode:<12}{R}  {b}  {B}{p50:5.1f} ms{R}")
    print()

def print_comparison(results):
    section("TOP-3 RESULT COMPARISON ACROSS ALL MODES", Y)
    modes = list(results.keys())
    W     = 21
    print()
    # header
    print("  " + "".join(f"{MODE_COLOR[m]}{B}{m:<{W}}{R}  " for m in modes))
    hline(W * 4 + 10)
    for i in range(3):
        title_row = "  "
        score_row = "  "
        for m in modes:
            col  = MODE_COLOR[m]
            rows = results[m]
            if i < len(rows):
                ttl  = textwrap.shorten(rows[i]["title"], width=W - 1, placeholder="…")
                s    = float(rows[i]["score"])
                sc   = score_color(s,
                                   float(results[m][0]["score"]) * 0.8,
                                   float(results[m][0]["score"]) * 0.5)
                title_row += f"{col}{ttl:<{W}}{R}  "
                score_row += f"{DIM}▸ {sc}{s:.4f}{DIM}{' ' * (W - 9)}{R}  "
            else:
                title_row += f"{' ' * W}  "
                score_row += f"{' ' * W}  "
        print(title_row)
        print(score_row)
    print()

# ── matplotlib charts ─────────────────────────────────────────────────────────
BG   = "#0d1117"
CARD = "#161b22"
BORDER = "#30363d"
TEXT = "#e6edf3"
MUTED= "#8b949e"
CHART_COLORS = {
    "BM25":      "#4c9ef0",
    "Vector":    "#a855f7",
    "Hybrid":    "#f59e0b",
    "Tri-modal": "#22c55e",
}

def _ax(ax):
    ax.set_facecolor(CARD)
    ax.tick_params(colors=MUTED, labelsize=9)
    for spine in ax.spines.values(): spine.set_color(BORDER)

def plot_latency(latencies, all_times):
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(13, 4.5), facecolor=BG)
    for ax in (ax1, ax2): _ax(ax)

    modes  = list(latencies.keys())
    p50s   = [latencies[m] for m in modes]
    colors = [CHART_COLORS[m] for m in modes]

    bars = ax1.bar(modes, p50s, color=colors, width=0.55, linewidth=0, zorder=3)
    ax1.set_facecolor(CARD)
    ax1.yaxis.grid(True, color=BORDER, linewidth=0.5, zorder=0)
    ax1.set_title("Query Latency — p50 (ms)", color=TEXT, fontsize=12, pad=12)
    ax1.set_ylabel("milliseconds", color=MUTED, fontsize=9)
    ax1.tick_params(axis="x", colors=TEXT)
    for bar_, val in zip(bars, p50s):
        ax1.text(bar_.get_x() + bar_.get_width() / 2, bar_.get_height() + 0.05,
                 f"{val:.1f} ms", ha="center", va="bottom",
                 color=TEXT, fontsize=10, fontweight="bold")

    bp = ax2.boxplot(
        [all_times[m] for m in modes], labels=modes, patch_artist=True,
        medianprops=dict(color="white", linewidth=2.5),
        boxprops=dict(linewidth=0), whiskerprops=dict(color=MUTED),
        capprops=dict(color=MUTED), flierprops=dict(marker=".", color=MUTED, markersize=4),
    )
    for patch, m in zip(bp["boxes"], modes):
        patch.set_facecolor(CHART_COLORS[m]); patch.set_alpha(0.85)
    ax2.yaxis.grid(True, color=BORDER, linewidth=0.5, zorder=0)
    ax2.set_title(f"Latency Distribution ({N_RUNS} runs)", color=TEXT, fontsize=12, pad=12)
    ax2.set_ylabel("milliseconds", color=MUTED, fontsize=9)
    ax2.tick_params(axis="x", colors=TEXT)

    fig.suptitle(f'IRDB Retrieval — "{QUERY}"', color=TEXT, fontsize=13, y=1.02)
    patches = [mpatches.Patch(color=CHART_COLORS[m], label=m) for m in modes]
    fig.legend(handles=patches, loc="lower center", ncol=4,
               facecolor=CARD, edgecolor=BORDER, labelcolor=TEXT, fontsize=9,
               bbox_to_anchor=(0.5, -0.08))
    plt.tight_layout()
    out = os.path.join(OUT, "latency.png")
    fig.savefig(out, dpi=150, bbox_inches="tight", facecolor=BG)
    plt.close()
    return out

def plot_overlap(results):
    modes  = list(results.keys())
    n      = len(modes)
    id_sets = {m: set(r["id"] for r in rows) for m, rows in results.items()}
    matrix = np.zeros((n, n))
    for i, a in enumerate(modes):
        for j, b in enumerate(modes):
            u = id_sets[a] | id_sets[b]
            matrix[i, j] = len(id_sets[a] & id_sets[b]) / len(u) if u else 0

    fig, ax = plt.subplots(figsize=(6.5, 5.5), facecolor=BG)
    _ax(ax)
    im = ax.imshow(matrix, cmap="Blues", vmin=0, vmax=1)
    ax.set_xticks(range(n)); ax.set_xticklabels(modes, color=TEXT, rotation=30, ha="right")
    ax.set_yticks(range(n)); ax.set_yticklabels(modes, color=TEXT)
    for i in range(n):
        for j in range(n):
            v = matrix[i, j]
            ax.text(j, i, f"{v:.2f}", ha="center", va="center",
                    color="white" if v < 0.55 else BG,
                    fontsize=11, fontweight="bold")
    cb = fig.colorbar(im, ax=ax)
    cb.ax.tick_params(colors=MUTED, labelsize=8)
    cb.set_label("Jaccard overlap", color=MUTED, fontsize=9)
    ax.set_title("Top-K Result Overlap (Jaccard)\nLow overlap = complementary signals",
                 color=TEXT, fontsize=11, pad=10)
    plt.tight_layout()
    out = os.path.join(OUT, "overlap.png")
    fig.savefig(out, dpi=150, bbox_inches="tight", facecolor=BG)
    plt.close()
    return out

def plot_graph(rows):
    try:
        import networkx as nx
        top_id = rows[0]["id"]
        with psycopg.connect(DB_URL, row_factory=dict_row) as conn:
            conn.execute("LOAD 'age'")
            conn.execute("SET search_path = ag_catalog, \"$user\", public")
            cur = conn.execute("""
                SELECT * FROM cypher('news_graph', $$
                  MATCH (a:Article {id: %s})-[r]->(n)
                  RETURN type(r) AS rel, labels(n)[0] AS ntype, n.name AS name
                $$, %s::agtype) AS (rel agtype, ntype agtype, name agtype)
            """, (top_id, str(top_id)))
            edges = cur.fetchall()

        G = nx.DiGraph()
        ttl = textwrap.shorten(rows[0]["title"], width=28, placeholder="…")
        center = f"Art#{top_id}"
        G.add_node(center, kind="article", label=f"📰 {ttl}")
        node_color_map, node_label_map = {center: CHART_COLORS["BM25"]}, {}
        for e in edges:
            ntype = str(e["ntype"]).strip('"')
            name  = str(e["name"]).strip('"')
            rel   = str(e["rel"]).strip('"')
            G.add_node(name, kind=ntype)
            G.add_edge(center, name, rel=rel)
            node_color_map[name] = CHART_COLORS["Tri-modal"] if ntype == "Category" else CHART_COLORS["Vector"]
            node_label_map[name] = name

        node_list = list(G.nodes)
        colors = [node_color_map.get(n, MUTED) for n in node_list]
        labels = {n: G.nodes[n].get("label", n) for n in node_list}

        fig, ax = plt.subplots(figsize=(11, 6.5), facecolor=BG)
        ax.set_facecolor(CARD); ax.axis("off")
        pos = nx.spring_layout(G, seed=42, k=2.2)
        nx.draw_networkx_nodes(G, pos, node_color=colors, node_size=1400,
                               ax=ax, alpha=0.92)
        nx.draw_networkx_labels(G, pos, labels, ax=ax,
                                font_size=7, font_color="white", font_weight="bold")
        nx.draw_networkx_edges(G, pos, ax=ax, edge_color=BORDER,
                               arrows=True, arrowsize=18, width=1.8,
                               connectionstyle="arc3,rad=0.12")
        edge_labels = nx.get_edge_attributes(G, "rel")
        nx.draw_networkx_edge_labels(G, pos, edge_labels, ax=ax,
                                     font_size=7, font_color=MUTED)
        patches = [
            mpatches.Patch(color=CHART_COLORS["BM25"],      label="Article (top BM25 hit)"),
            mpatches.Patch(color=CHART_COLORS["Tri-modal"], label="Category node"),
            mpatches.Patch(color=CHART_COLORS["Vector"],    label="Entity node"),
        ]
        ax.legend(handles=patches, facecolor=CARD, edgecolor=BORDER,
                  labelcolor=TEXT, fontsize=9, loc="lower left")
        ax.set_title(f"news_graph: 1-hop neighbourhood of #{top_id}",
                     color=TEXT, fontsize=11, pad=10)
        plt.tight_layout()
        out = os.path.join(OUT, "graph.png")
        fig.savefig(out, dpi=150, bbox_inches="tight", facecolor=BG)
        plt.close()
        return out
    except Exception:
        return None

# ── main ──────────────────────────────────────────────────────────────────────
def main():
    print(f"\n{B}► query:{R} {C}'{QUERY}'{R}   "
          f"{DIM}embedding via {EMBED_MODEL} …{R}", end="", flush=True)
    qv = np.array(embed(QUERY), dtype=np.float32)
    print(f"  {G}✓{R}\n")

    latencies, all_times, results = {}, {}, {}
    tricat = "Sci/Tech"

    with psycopg.connect(DB_URL, row_factory=dict_row) as conn:
        conn.execute("LOAD 'age'")
        conn.execute("SET search_path = ag_catalog, \"$user\", public")
        cur = conn.cursor()

        rows, times, p50 = timed(run_bm25, cur, QUERY)
        latencies["BM25"] = p50; all_times["BM25"] = times; results["BM25"] = rows

        rows, times, p50 = timed(run_vector, cur, qv)
        latencies["Vector"] = p50; all_times["Vector"] = times; results["Vector"] = rows

        rows, times, p50 = timed(run_hybrid, cur, QUERY, qv)
        latencies["Hybrid"] = p50; all_times["Hybrid"] = times; results["Hybrid"] = rows

        def _tri(*_): return run_trimodal(cur, QUERY, qv)
        raw, times, p50 = timed(_tri)
        tri_rows, tricat = raw
        latencies["Tri-modal"] = p50; all_times["Tri-modal"] = times
        results["Tri-modal"] = tri_rows

    print(f"  {DIM}category constraint (tri-modal):{R} {G}{tricat}{R}\n")

    for mode, p50 in latencies.items():
        col = MODE_COLOR[mode]
        mn, mx = min(all_times[mode]), max(all_times[mode])
        print(f"  {col}{B}{mode:<12}{R}  p50={B}{p50:6.1f} ms{R}  "
              f"min={mn:5.1f}  max={mx:5.1f}  hits={len(results[mode])}")

    for mode, rows in results.items():
        print_results(mode, rows, MODE_COLOR[mode])

    print_latency_bars(latencies)
    print_comparison(results)

    lat_png = plot_latency(latencies, all_times)
    ovl_png = plot_overlap(results)
    grph_png = plot_graph(list(results["BM25"]))

    print(f"  {G}✓ wrote{R} {lat_png}")
    print(f"  {G}✓ wrote{R} {ovl_png}")
    if grph_png:
        print(f"  {G}✓ wrote{R} {grph_png}")
    print(f"\n  {DIM}► open the PNGs in {OUT}{R}\n")

if __name__ == "__main__":
    main()
