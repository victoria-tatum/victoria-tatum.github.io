#!/usr/bin/env python3
"""Month-by-month YouTube video search with adaptive paging.

For each month in a range, runs one search (page 1, up to 50 results). Then, with
whatever quota budget remains, fetches page 2 for the months whose page 1 looked
most on-topic (highest share of results that mention Texas), since those months
are the most likely to have more relevant videos.

Each search.list call costs 100 quota units, whatever the page size, so this
script always asks for 50 results. The key is read from the environment, sent in
a request header, and never printed.

Outputs (in --out-dir)
    search_results.jsonl   one line per (video, month, query) hit
    search_state.json      progress, for resuming (pages done, next page tokens)
    search_candidates.json unique videos, newest unseen first, each with a
                           "texas_hit" flag; videos already in --exclude are
                           marked "known": true

Example
    python3 methodology/scripts/search_videos.py --query "Texas teacher shortage" --start 2019-08 \
        --end 2024-05 --out-dir rerun/search --exclude methodology/intermediate/seed_videos.json \
        --max-pages 1 --max-units 6000
"""

from __future__ import annotations

import argparse
import calendar
import html
import json
import os
import re
import sys
from pathlib import Path

import collect_comments_json as cj

TEXAS_RE = re.compile(
    r"\b(texas|texan|texans|tx|isd|hisd|aisd|tea|abbott|houston|dallas|austin|san antonio|"
    r"fort worth|el paso|lubbock|amarillo|waco|corpus christi|plano|garland|mesquite|"
    r"arlington|irving|fort bend|cy-fair|katy|killeen|beaumont|odessa|midland|tsta|"
    r"texas aft|kxan|khou|wfaa|kvue|ksat|kens|kprc|ketk|kcbd)\b",
    re.IGNORECASE,
)


def months(start: str, end: str):
    year, month = (int(p) for p in start.split("-"))
    end_year, end_month = (int(p) for p in end.split("-"))
    while (year, month) <= (end_year, end_month):
        yield f"{year}-{month:02d}"
        month += 1
        if month == 13:
            year, month = year + 1, 1


def month_bounds(month: str) -> tuple[str, str]:
    year, mon = (int(p) for p in month.split("-"))
    last = calendar.monthrange(year, mon)[1]
    return f"{month}-01T00:00:00Z", f"{month}-{last:02d}T23:59:59Z"


def search_page(client: cj.Client, query: str, month: str, page_token: str | None, size: int) -> dict:
    after, before = month_bounds(month)
    params = {
        "part": "snippet",
        "type": "video",
        "q": query,
        "maxResults": size,
        "order": "relevance",
        "regionCode": "US",
        "relevanceLanguage": "en",
        "publishedAfter": after,
        "publishedBefore": before,
    }
    if page_token:
        params["pageToken"] = page_token
    return client.get("search", params)


def to_rows(data: dict, query: str, month: str, page: int) -> list[dict]:
    rows = []
    for item in data.get("items", []):
        video_id = (item.get("id") or {}).get("videoId")
        snippet = item.get("snippet") or {}
        if not video_id:
            continue
        title = html.unescape(snippet.get("title", ""))
        description = html.unescape(snippet.get("description", ""))
        channel = html.unescape(snippet.get("channelTitle", ""))
        rows.append({
            "video_id": video_id,
            "title": title,
            "channel_title": channel,
            "published_at": snippet.get("publishedAt", ""),
            "description": description[:200],
            "texas_hit": bool(TEXAS_RE.search(" ".join((title, description, channel)))),
            "query": query,
            "month": month,
            "page": page,
        })
    return rows


def load_state(path: Path) -> dict:
    if path.exists():
        return json.loads(path.read_text(encoding="utf-8"))
    return {"pages": {}}


def save_state(path: Path, state: dict) -> None:
    cj.write_text_atomic(path, json.dumps(state, indent=1, sort_keys=True) + "\n")


def append_rows(path: Path, rows: list[dict]) -> None:
    with path.open("a", encoding="utf-8") as fh:
        for row in rows:
            fh.write(json.dumps(row, ensure_ascii=False) + "\n")


def run(client: cj.Client, args) -> int:
    out_dir = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)
    results_path = out_dir / "search_results.jsonl"
    state_path = out_dir / "search_state.json"
    state = load_state(state_path)
    pages = state["pages"]  # key "query|month" -> {"done": n, "next": token|None, "hit_rate": x, "count": n}

    def key(month): return f"{args.query}|{month}"

    try:
        # Pass 1: page 1 for every month.
        for month in months(args.start, args.end):
            if key(month) in pages:
                continue
            data = search_page(client, args.query, month, None, args.results)
            rows = to_rows(data, args.query, month, 1)
            append_rows(results_path, rows)
            hits = sum(r["texas_hit"] for r in rows)
            pages[key(month)] = {"done": 1, "next": data.get("nextPageToken"), "count": len(rows),
                                 "hit_rate": round(hits / len(rows), 3) if rows else 0.0}
            save_state(state_path, state)
            print(f"{month} p1: {len(rows)} results, {hits} mention Texas (units used: {client.units})")

        # Pass 2+: further pages for the most on-topic months, while budget lasts.
        while True:
            open_months = [(m, pages[key(m)]) for m in months(args.start, args.end)
                           if key(m) in pages and pages[key(m)]["next"]
                           and pages[key(m)]["done"] < args.max_pages
                           and pages[key(m)]["hit_rate"] >= args.page2_min_hit_rate]
            if not open_months:
                break
            open_months.sort(key=lambda t: (-t[1]["hit_rate"], t[0]))
            month, info = open_months[0]
            data = search_page(client, args.query, month, info["next"], args.results)
            info["done"] += 1
            rows = to_rows(data, args.query, month, info["done"])
            append_rows(results_path, rows)
            hits = sum(r["texas_hit"] for r in rows)
            info["next"] = data.get("nextPageToken")
            info["count"] += len(rows)
            save_state(state_path, state)
            print(f"{month} p{info['done']}: {len(rows)} results, {hits} mention Texas (units used: {client.units})")
    except cj.BudgetReached:
        print(f"Reached --max-units ({client.max_units}); stopping. Re-run to continue.", file=sys.stderr)
    except cj.ApiError as exc:
        save_state(state_path, state)
        if exc.reason in cj.QUOTA_REASONS:
            print("Daily API quota exhausted for this key; progress saved.", file=sys.stderr)
            return 2
        print(f"API error: {exc}", file=sys.stderr)
        return 1
    return 0


def write_candidates(out_dir: Path, exclude: Path | None) -> dict:
    known: set[str] = set()
    if exclude:
        data = json.loads(exclude.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            data = data.get("videos", [])
        known = {str(v["video_id"]) for v in data}
    unique: dict[str, dict] = {}
    path = out_dir / "search_results.jsonl"
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            row = json.loads(line)
            unique.setdefault(row["video_id"], row)
    candidates = []
    for row in unique.values():
        row = dict(row)
        row["known"] = row["video_id"] in known
        candidates.append(row)
    candidates.sort(key=lambda r: (r["published_at"], r["video_id"]))
    cj.write_text_atomic(out_dir / "search_candidates.json",
                         json.dumps(candidates, ensure_ascii=False, indent=1) + "\n")
    new = [c for c in candidates if not c["known"]]
    return {
        "unique_videos": len(candidates),
        "already_known": len(candidates) - len(new),
        "new": len(new),
        "new_mentioning_texas": sum(c["texas_hit"] for c in new),
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Month-by-month search with adaptive paging.")
    parser.add_argument("--query", required=True)
    parser.add_argument("--start", required=True, help="first month, YYYY-MM")
    parser.add_argument("--end", required=True, help="last month, YYYY-MM")
    parser.add_argument("--out-dir", required=True, type=Path)
    parser.add_argument("--exclude", type=Path, help="video list JSON; matching IDs are marked known")
    parser.add_argument("--results", type=int, default=50, help="results per page (max 50)")
    parser.add_argument("--max-pages", type=int, default=2)
    parser.add_argument("--page2-min-hit-rate", type=float, default=0.5,
                        help="only fetch further pages for months where this share of page 1 mentions Texas")
    parser.add_argument("--max-units", type=int, default=4500)
    parser.add_argument("--key-env", default="YOUTUBE_API_KEY")
    args = parser.parse_args(argv)

    api_key = os.environ.get(args.key_env, "").strip()
    if not api_key:
        sys.exit(f"Set the {args.key_env} environment variable to your YouTube Data API key.")
    client = cj.Client(api_key, args.max_units)
    code = run(client, args)
    summary = write_candidates(args.out_dir, args.exclude)
    summary["api_units_used_this_run"] = client.units
    print(json.dumps(summary, indent=2))
    return code


if __name__ == "__main__":
    sys.exit(main())
