#!/usr/bin/env python3
"""Build the compact data file for the explorer (explorer/data.js).

Reads the collected dataset and writes only numbers and public video metadata:
no comment text, no author names or IDs. Authors are replaced by an anonymous
index so the explorer can count distinct commenters.

    python3 methodology/scripts/build_explorer_data.py --dataset data/dataset.json --out explorer/data.js
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import collect_comments_json as cj


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Build explorer/data.js from the dataset.")
    parser.add_argument("--dataset", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args(argv)

    dataset = json.loads(args.dataset.read_text(encoding="utf-8"))
    videos, cols = [], {"v": [], "d": [], "l": [], "r": [], "a": [], "n": []}
    authors: dict[str, int] = {}

    def add(video_index: int, comment: dict, is_reply: bool) -> None:
        author = comment.get("author_channel_id") or ""
        if author:
            author_index = authors.setdefault(author, len(authors))
        else:
            author_index = -1  # unknown author
        cols["v"].append(video_index)
        cols["d"].append(comment["published_at"][:10])
        cols["l"].append(int(comment.get("like_count", 0)))
        cols["r"].append(1 if is_reply else 0)
        cols["a"].append(author_index)
        cols["n"].append(len(comment.get("text", "")))

    for index, video in enumerate(dataset["videos"]):
        videos.append({
            "id": video["video_id"],
            "title": video["title"],
            "channel": video["channel_title"],
            "pub": video["published_at"][:10],
            "topic": video.get("topic_group", ""),
            "even": bool(video.get("in_even_sample", False)),
            "views": video.get("view_count"),
            "reported": video.get("comment_count_reported"),
            "status": video["collection_status"],
        })
        for comment in video["comments"]:
            add(index, comment, False)
            for reply in comment["replies"]:
                add(index, reply, True)

    payload = {
        "meta": {
            "videos": len(videos),
            "rows": len(cols["v"]),
            "source": args.dataset.name,
            "study_window": ["2019-08-01", "2024-05-31"],
        },
        "videos": videos,
        "rows": cols,
    }
    args.out.parent.mkdir(parents=True, exist_ok=True)
    text = "window.EXPLORER_DATA = " + json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + ";\n"
    cj.write_text_atomic(args.out, text)
    print(f"wrote {args.out}: {len(videos)} videos, {len(cols['v'])} rows, "
          f"{len(authors)} distinct authors, {len(text) / 1e6:.2f} MB")
    return 0


if __name__ == "__main__":
    sys.exit(main())
