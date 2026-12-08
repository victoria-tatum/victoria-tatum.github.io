#!/usr/bin/env python3
"""Collect YouTube comments and replies into JSON, linked to their videos.

Input:  videos.json, a list of objects with a "video_id" and optional "title",
        "channel_title" and "published_at" (also accepts {"videos": [...]}).

Output (in --out-dir):
    dataset.json    {"summary": {...}, "videos": [ {video fields...,
                    "comments": [ {comment fields..., "replies": [...]} ]} ]}
                    Each comment and reply also carries its own video_id.
    comments.jsonl  the same comments flattened, one JSON object per line
                    (comments and replies), each with video_id, video_title,
                    thread_id and parent_id. Convenient for offline filtering.
    by_video/       one checkpoint file per video, which makes runs resumable.

dataset.json and comments.jsonl contain no timestamps from the run, so the same
collected data always produces byte-identical files.

Setup
-----
Create a YouTube Data API v3 key (restricted to that API) and put it in the
environment. The key is read from the environment only, sent in a request
header (so it is not in URLs), and never printed:

    export YOUTUBE_API_KEY='...'

Run
---
    python3 methodology/scripts/collect_comments_json.py --videos data/videos.json --out-dir rerun/data

Notes
-----
- Comment text is requested as plain text (no HTML entities or <br> tags).
- No date filter is applied. Filter on "published_at" offline.
- Quota: commentThreads.list and comments.list cost 1 unit per call (up to 100
  items). Replies beyond the 5 returned inline cost extra comments.list calls.
  --max-units stops before the budget is exceeded. Re-run to resume.
- Standard library only.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

API_BASE = "https://www.googleapis.com/youtube/v3"
VIDEO_ID_RE = re.compile(r"^[A-Za-z0-9_-]{11}$")
MAX_ATTEMPTS = 5
# Optional per-video fields carried from the video list into the dataset.
EXTRA_KEYS = ("topic_group", "view_count", "comment_count_reported", "duration", "language",
              "in_even_sample", "even_sample_month")

SKIP_REASONS = {
    "commentsDisabled": "comments_disabled",
    "videoNotFound": "video_not_found",
}
QUOTA_REASONS = {"quotaExceeded", "dailyLimitExceeded"}
RETRY_REASONS = {"rateLimitExceeded", "userRateLimitExceeded", "backendError", "internalError",
                 "processingFailure"}


class ApiError(Exception):
    def __init__(self, status: int, reason: str, message: str):
        super().__init__(f"HTTP {status} {reason}: {message}")
        self.status = status
        self.reason = reason
        self.message = message


class BudgetReached(Exception):
    """Raised when the local --max-units budget is used up."""


def parse_api_error(exc: urllib.error.HTTPError) -> ApiError:
    try:
        err = json.load(exc)["error"]
        reason = (err.get("errors") or [{}])[0].get("reason", "")
        return ApiError(exc.code, reason, err.get("message", ""))
    except Exception:
        return ApiError(exc.code, "", "")


class Client:
    def __init__(self, api_key: str, max_units: int):
        self._key = api_key  # sent as a header, never placed in URLs or logs
        self.max_units = max_units
        self.units = 0

    def get(self, resource: str, params: dict) -> dict:
        request = urllib.request.Request(
            f"{API_BASE}/{resource}?{urllib.parse.urlencode(params)}",
            headers={"x-goog-api-key": self._key, "Accept": "application/json"},
        )
        delay = 2.0
        # Quota cost per call: search.list is 100 units, the other endpoints used here are 1.
        cost = 100 if resource == "search" else 1
        for attempt in range(1, MAX_ATTEMPTS + 1):
            if self.units + cost > self.max_units:
                raise BudgetReached()
            self.units += cost  # count conservatively, including failed attempts
            try:
                with urllib.request.urlopen(request, timeout=30) as response:
                    return json.load(response)
            except urllib.error.HTTPError as exc:
                error = parse_api_error(exc)
                retryable = exc.code >= 500 or error.reason in RETRY_REASONS
                if not retryable or attempt == MAX_ATTEMPTS:
                    raise error from None
            except (urllib.error.URLError, TimeoutError, ConnectionError):
                if attempt == MAX_ATTEMPTS:
                    raise
            time.sleep(delay)
            delay = min(delay * 2, 30.0)
        raise RuntimeError("unreachable")


def fetch_replies(client: Client, parent_id: str) -> list[dict]:
    replies: list[dict] = []
    token = None
    while True:
        params = {"part": "snippet", "parentId": parent_id, "maxResults": 100, "textFormat": "plainText"}
        if token:
            params["pageToken"] = token
        data = client.get("comments", params)
        replies.extend(data.get("items", []))
        token = data.get("nextPageToken")
        if not token:
            return replies


def comment_obj(video_id: str, comment: dict, parent_id: str | None) -> dict:
    s = comment["snippet"]
    return {
        "comment_id": comment["id"],
        "video_id": video_id,
        "parent_id": parent_id,
        "author_display_name": s.get("authorDisplayName", ""),
        "author_channel_id": (s.get("authorChannelId") or {}).get("value", ""),
        "text": s.get("textDisplay", ""),
        "like_count": s.get("likeCount", 0),
        "published_at": s.get("publishedAt", ""),
        "updated_at": s.get("updatedAt", ""),
    }


def page_threads(client: Client, video_id: str, order: str, found: dict) -> None:
    """Page through a video's comment threads, adding new ones to 'found'."""
    token = None
    while True:
        params = {
            "part": "snippet,replies",
            "videoId": video_id,
            "maxResults": 100,
            "order": order,
            "textFormat": "plainText",
        }
        if token:
            params["pageToken"] = token
        data = client.get("commentThreads", params)
        for item in data.get("items", []):
            top = item["snippet"]["topLevelComment"]
            if top["id"] in found:
                continue
            total = int(item["snippet"].get("totalReplyCount", 0))
            inline = (item.get("replies") or {}).get("comments", [])
            replies = inline if len(inline) >= total else fetch_replies(client, top["id"])
            found[top["id"]] = (top, total, replies)
        token = data.get("nextPageToken")
        if not token:
            return


def collect_comments(client: Client, video_id: str) -> tuple[list[dict], str, str]:
    """Return (comments, status, detail); each comment has a nested 'replies' list.

    YouTube sometimes fails deep paging with a 400 "processingFailure". Then the
    threads gathered so far are kept and the video is paged again in relevance
    order to fill the gaps. If that also fails, the result is marked "partial".
    """
    found: dict = {}
    status, detail = "ok", ""
    try:
        page_threads(client, video_id, "time", found)
    except ApiError as exc:
        if exc.reason != "processingFailure" or not found:
            raise
        got = len(found)
        try:
            page_threads(client, video_id, "relevance", found)
            detail = (f"time-ordered paging failed after {got} threads (processingFailure); "
                      f"completed using relevance order")
        except ApiError as exc2:
            if exc2.reason != "processingFailure":
                raise
            status = "partial"
            detail = (f"paging failed (processingFailure) in time order after {got} threads and in "
                      f"relevance order after {len(found)} total threads; collection is incomplete")

    # Deterministic order: threads by time then id, replies by time then id.
    raw_threads = sorted(found.values(), key=lambda t: (t[0]["snippet"]["publishedAt"], t[0]["id"]))
    comments = []
    for top, total, replies in raw_threads:
        obj = comment_obj(video_id, top, None)
        obj["reply_count_reported"] = total
        obj["replies"] = [
            comment_obj(video_id, r, r["snippet"].get("parentId") or top["id"])
            for r in sorted(replies, key=lambda c: (c["snippet"]["publishedAt"], c["id"]))
        ]
        comments.append(obj)
    return comments, status, detail


def video_record(meta: dict, status: str, detail: str, comments: list[dict]) -> dict:
    record = {
        "video_id": meta["video_id"],
        "url": f"https://www.youtube.com/watch?v={meta['video_id']}",
        "title": meta["title"],
        "channel_title": meta["channel_title"],
        "published_at": meta["published_at"],
    }
    for key in EXTRA_KEYS:
        if key in meta:
            record[key] = meta[key]
    record.update({
        "collection_status": status,
        "collection_detail": detail,
        "top_level_comment_count": len(comments),
        "reply_count": sum(len(c["replies"]) for c in comments),
        "comments": comments,
    })
    return record


def write_text_atomic(path: Path, text: str) -> None:
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    os.replace(tmp, path)


def save_checkpoint(by_video_dir: Path, record: dict) -> None:
    payload = {
        "fetched_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "video": record,
    }
    write_text_atomic(by_video_dir / f"{record['video_id']}.json",
                      json.dumps(payload, ensure_ascii=False, indent=2) + "\n")


def load_videos(path: Path) -> list[dict]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict):
        data = data.get("videos", [])
    if not isinstance(data, list):
        sys.exit(f"{path} must contain a JSON list of video objects.")
    videos: list[dict] = []
    seen: set[str] = set()
    for index, row in enumerate(data):
        video_id = str((row or {}).get("video_id", "")).strip()
        # Video IDs become file names, so accept only the real ID format.
        if not VIDEO_ID_RE.match(video_id):
            print(f"item {index}: skipping invalid video_id {video_id!r}", file=sys.stderr)
            continue
        if video_id in seen:
            continue
        seen.add(video_id)
        meta = {
            "video_id": video_id,
            "title": str(row.get("title", "")).strip(),
            "channel_title": str(row.get("channel_title", "")).strip(),
            "published_at": str(row.get("published_at", "")).strip(),
        }
        for key in EXTRA_KEYS:
            if key in row:
                meta[key] = row[key]
        videos.append(meta)
    if not videos:
        sys.exit("No valid video IDs found in the input file.")
    return videos


def fetch_all(client: Client, videos: list[dict], by_video_dir: Path, refetch: bool) -> int:
    total = len(videos)
    for index, meta in enumerate(videos, start=1):
        video_id = meta["video_id"]
        if (by_video_dir / f"{video_id}.json").exists() and not refetch:
            print(f"[{index}/{total}] {video_id}: already collected, skipping")
            continue
        try:
            comments, status, detail = collect_comments(client, video_id)
        except ApiError as exc:
            if exc.reason in SKIP_REASONS:
                save_checkpoint(by_video_dir, video_record(meta, SKIP_REASONS[exc.reason], exc.message, []))
                print(f"[{index}/{total}] {video_id}: {SKIP_REASONS[exc.reason]}")
                continue
            if exc.reason == "processingFailure":
                save_checkpoint(by_video_dir, video_record(meta, "api_error", exc.reason, []))
                print(f"[{index}/{total}] {video_id}: api_error (processingFailure), continuing")
                continue
            if exc.reason in QUOTA_REASONS:
                print("Daily API quota exhausted. Re-run after it resets to resume.", file=sys.stderr)
                return 2
            print(f"API error on {video_id}: {exc}", file=sys.stderr)
            return 1
        except BudgetReached:
            print(f"Reached --max-units ({client.max_units}). Re-run to resume with a new budget.",
                  file=sys.stderr)
            return 2
        except (urllib.error.URLError, TimeoutError, ConnectionError) as exc:
            print(f"Network error on {video_id}: {exc}", file=sys.stderr)
            return 1
        record = video_record(meta, status, detail, comments)
        save_checkpoint(by_video_dir, record)
        print(f"[{index}/{total}] {video_id}: {record['top_level_comment_count']} comments, "
              f"{record['reply_count']} replies, status={status} (units used: {client.units})")
        if detail:
            print(f"    note: {detail}")
    return 0


def flat_rows(record: dict):
    base = {
        "video_id": record["video_id"],
        "video_title": record["title"],
        "video_channel": record["channel_title"],
        "video_published_at": record["published_at"],
    }
    if "topic_group" in record:
        base["video_topic_group"] = record["topic_group"]
    for comment in record["comments"]:
        thread_id = comment["comment_id"]
        for obj in [comment] + comment["replies"]:
            row = dict(base)
            row.update({
                "thread_id": thread_id,
                "comment_id": obj["comment_id"],
                "parent_id": obj["parent_id"],
                "is_reply": obj["parent_id"] is not None,
                "author_display_name": obj["author_display_name"],
                "author_channel_id": obj["author_channel_id"],
                "text": obj["text"],
                "like_count": obj["like_count"],
                "published_at": obj["published_at"],
                "updated_at": obj["updated_at"],
                "thread_reply_count": comment["reply_count_reported"],
            })
            yield row


def merge(videos: list[dict], by_video_dir: Path, out_dir: Path) -> dict:
    records = []
    for meta in videos:
        path = by_video_dir / f"{meta['video_id']}.json"
        if path.exists():
            saved = json.loads(path.read_text(encoding="utf-8"))["video"]
            # Video metadata always comes from the current video list; the
            # checkpoint supplies only the collected comments and status.
            records.append(video_record(meta, saved["collection_status"],
                                        saved["collection_detail"], saved["comments"]))
        else:
            records.append(video_record(meta, "not_collected", "", []))

    statuses: dict[str, int] = {}
    for record in records:
        statuses[record["collection_status"]] = statuses.get(record["collection_status"], 0) + 1
    summary = {
        "videos_requested": len(records),
        "videos_by_status": dict(sorted(statuses.items())),
        "top_level_comments": sum(r["top_level_comment_count"] for r in records),
        "replies": sum(r["reply_count"] for r in records),
    }

    dataset = {"summary": summary, "videos": records}
    write_text_atomic(out_dir / "dataset.json", json.dumps(dataset, ensure_ascii=False, indent=2) + "\n")
    lines = [json.dumps(row, ensure_ascii=False) for record in records for row in flat_rows(record)]
    write_text_atomic(out_dir / "comments.jsonl", "".join(line + "\n" for line in lines))
    return summary


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Collect YouTube comments and replies into JSON.")
    parser.add_argument("--videos", required=True, type=Path, help="JSON list of videos (needs video_id)")
    parser.add_argument("--out-dir", type=Path, default=Path("out"))
    parser.add_argument("--max-units", type=int, default=8000,
                        help="stop before using more than this many API quota units (default 8000)")
    parser.add_argument("--key-env", default="YOUTUBE_API_KEY",
                        help="environment variable holding the API key")
    parser.add_argument("--refetch", action="store_true", help="re-collect videos already done")
    parser.add_argument("--merge-only", action="store_true",
                        help="rebuild the output files from existing checkpoints, no API calls")
    args = parser.parse_args(argv)

    videos = load_videos(args.videos)
    by_video_dir = args.out_dir / "by_video"
    by_video_dir.mkdir(parents=True, exist_ok=True)

    exit_code = 0
    if not args.merge_only:
        api_key = os.environ.get(args.key_env, "").strip()
        if not api_key:
            sys.exit(f"Set the {args.key_env} environment variable to your YouTube Data API key.")
        client = Client(api_key, args.max_units)
        exit_code = fetch_all(client, videos, by_video_dir, args.refetch)
        print(f"API units used this run: {client.units}")

    summary = merge(videos, by_video_dir, args.out_dir)
    print(json.dumps(summary, indent=2))
    print(f"Wrote {args.out_dir / 'dataset.json'} and {args.out_dir / 'comments.jsonl'}")
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
