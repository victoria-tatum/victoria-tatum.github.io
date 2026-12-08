#!/usr/bin/env python3
"""Build an enriched video list for the comment collector.

Takes the existing video list plus new candidate IDs, asks the YouTube Data API
(videos.list, 1 quota unit per 50 videos) for each video's real title, channel,
publish date, language, view count and reported comment count, applies the
study filters, and writes a new video list.

Filters (videos that fail are dropped and listed in the report):
  - published inside the window (default 2019-08-01 to 2024-05-31)
  - not clearly non-English (videos with no language metadata are kept)
  - exists and is public

Inputs
  --existing    current video list JSON (e.g. seed_videos.json); kept as topic group
                "shortage_staffing" unless it already has a topic_group
  --candidates  JSON list of {"video_id": "...", "topic_group": "shortage_staffing" |
                "pay_certification_other"} (plain ID strings are also accepted)
                (plain ID strings are also accepted)

Outputs
  --out     enriched video list JSON (never overwrites the existing list unless
            you pass the same path)
  --report  JSON report: counts, exclusions with reasons, units used

The API key is read from the environment (default YOUTUBE_API_KEY), sent in a
request header, and never printed.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

import collect_comments_json as cj


def chunks(items: list, size: int):
    for start in range(0, len(items), size):
        yield items[start:start + size]


def load_candidates(path: Path) -> dict[str, str]:
    data = json.loads(path.read_text(encoding="utf-8"))
    tiers: dict[str, str] = {}
    for index, item in enumerate(data):
        if isinstance(item, str):
            item = {"video_id": item}
        video_id = str(item.get("video_id", "")).strip()
        if not cj.VIDEO_ID_RE.match(video_id):
            print(f"candidate {index}: skipping invalid video_id {video_id!r}", file=sys.stderr)
            continue
        tiers.setdefault(video_id, item.get("topic_group", "shortage_staffing"))
    return tiers


def fetch_metadata(client: cj.Client, ids: list[str]) -> dict[str, dict]:
    found: dict[str, dict] = {}
    for batch in chunks(ids, 50):
        data = client.get("videos", {"part": "snippet,statistics,contentDetails", "id": ",".join(batch)})
        for item in data.get("items", []):
            snippet = item["snippet"]
            stats = item.get("statistics", {})
            found[item["id"]] = {
                "title": snippet.get("title", ""),
                "channel_title": snippet.get("channelTitle", ""),
                "published_at": snippet.get("publishedAt", ""),
                "language": snippet.get("defaultAudioLanguage") or snippet.get("defaultLanguage") or "",
                "duration": (item.get("contentDetails") or {}).get("duration", ""),
                "view_count": int(stats["viewCount"]) if "viewCount" in stats else None,
                "comment_count_reported": int(stats["commentCount"]) if "commentCount" in stats else None,
            }
    return found


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Build an enriched, filtered video list.")
    parser.add_argument("--existing", type=Path, help="existing video list JSON")
    parser.add_argument("--candidates", type=Path, help="candidate IDs JSON")
    parser.add_argument("--even-sample", type=Path,
                        help="even_sample.json from select_candidates.py; marks videos in the even sample")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--report", required=True, type=Path)
    parser.add_argument("--window-start", default="2019-08-01")
    parser.add_argument("--window-end", default="2024-05-31")
    parser.add_argument("--key-env", default="YOUTUBE_API_KEY")
    parser.add_argument("--max-units", type=int, default=100)
    args = parser.parse_args(argv)

    api_key = os.environ.get(args.key_env, "").strip()
    if not api_key:
        sys.exit(f"Set the {args.key_env} environment variable to your YouTube Data API key.")

    tiers: dict[str, str] = {}
    if args.existing:
        for video in cj.load_videos(args.existing):
            tiers[video["video_id"]] = video.get("topic_group", "shortage_staffing")
    if args.candidates:
        for video_id, tier in load_candidates(args.candidates).items():
            tiers.setdefault(video_id, tier)
    if not tiers:
        sys.exit("No video IDs given.")

    even_sample: dict[str, str] = {}
    if args.even_sample:
        even_sample = {f["video_id"]: f["even_sample_month"]
                       for f in json.loads(args.even_sample.read_text(encoding="utf-8"))}

    client = cj.Client(api_key, args.max_units)
    metadata = fetch_metadata(client, list(tiers))

    kept, excluded = [], []
    for video_id, tier in tiers.items():
        meta = metadata.get(video_id)
        if meta is None:
            excluded.append({"video_id": video_id, "reason": "not_found_or_not_public"})
            continue
        day = meta["published_at"][:10]
        if not (args.window_start <= day <= args.window_end):
            excluded.append({"video_id": video_id, "title": meta["title"], "reason": f"published_outside_window ({day})"})
            continue
        # "zxx" (no linguistic content) and "und" (undetermined) say nothing about English.
        language = meta["language"].lower()
        if language and language not in ("zxx", "und") and not language.startswith("en"):
            excluded.append({"video_id": video_id, "title": meta["title"], "reason": f"non_english ({meta['language']})"})
            continue
        kept.append({"video_id": video_id, **meta, "topic_group": tier,
                     "in_even_sample": video_id in even_sample,
                     "even_sample_month": even_sample.get(video_id, "")})

    kept.sort(key=lambda v: (v["published_at"], v["video_id"]))
    cj.write_text_atomic(args.out, json.dumps(kept, ensure_ascii=False, indent=1) + "\n")

    by_tier: dict[str, int] = {}
    for video in kept:
        by_tier[video["topic_group"]] = by_tier.get(video["topic_group"], 0) + 1
    report = {
        "requested": len(tiers),
        "kept": len(kept),
        "kept_by_topic_group": dict(sorted(by_tier.items())),
        "reported_comments_total": sum(v["comment_count_reported"] or 0 for v in kept),
        "videos_with_comments_disabled_or_unreported": sum(1 for v in kept if v["comment_count_reported"] is None),
        "excluded": excluded,
        "api_units_used": client.units,
    }
    cj.write_text_atomic(args.report, json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({k: v for k, v in report.items() if k != "excluded"}, indent=2))
    print(f"excluded: {len(excluded)} (details in {args.report})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
