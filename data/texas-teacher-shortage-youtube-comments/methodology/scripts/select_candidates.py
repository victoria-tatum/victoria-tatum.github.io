#!/usr/bin/env python3
"""Rule-based selection of videos from the monthly search results.

One rule, applied identically to every month, so the sample is not shaped by
month-by-month judgment. Only page 1 of each month's search (the 50 top results
by relevance) is used. The videos that pass form the "even sample".

A video passes if, in its title + description (channel names are ignored):
  1. it mentions Texas (state, a Texas city, a Texas ISD, TEA, the governor ...), and
  2. it is about teachers (teacher, educator, substitute, ...), and
  3. it matches a topic rule, which also sets its topic group:
       shortage_staffing      - shortage, vacancies, quitting/leaving, resignations,
                                retention, staffing, substitutes, task force,
                                recruiting/hiring, uncertified teachers
       pay_certification_other - pay and salary, raises, certification, pensions,
                                retirement, four-day weeks, unions
                                (only when no shortage/staffing term matched)

These groups are our own keyword-based labels, not a validated classification.

Outputs (in --out-dir)
    even_sample.json         every passing page-1 video (known or new), with its
                             topic group and the search month that produced it
    candidates_new.json      passing videos not already in --existing, as
                             {"video_id", "topic_group"} for build_video_list.py
    selection_report.json    per-month counts and the rules used
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import collect_comments_json as cj

SHORTAGE_STAFFING = "shortage_staffing"
PAY_CERTIFICATION_OTHER = "pay_certification_other"

TEXAS = re.compile(
    r"\b(texas|texan|texans|tx|isd|hisd|aisd|cisd|tea|abbott|houston|dallas|austin|san antonio|"
    r"fort worth|el paso|lubbock|amarillo|waco|corpus christi|plano|garland|mesquite|arlington|"
    r"irving|fort bend|cy-fair|katy|killeen|beaumont|odessa|midland|tsta|texas aft|uvalde)\b", re.I)
TEACHER = re.compile(r"teach|educator|substitute|school staff|classroom", re.I)
SHORTAGE_RULE = re.compile(
    r"(shortage|vacanc|quit|leaving|leave the|left the|resign|attrition|turnover|exodus|"
    r"staffing|short-staffed|substitute|task ?force|retention|retain|burn ?out|overload|"
    r"recruit|hiring|hire\b|hires\b|uncertified|non-certified|teacher crisis|crisis in)", re.I)
PAY_OTHER_RULE = re.compile(r"(pay\b|salar|raise|certif|pension|retire|four-day|4-day|union|tsta|aft\b)", re.I)


def classify(row: dict) -> str | None:
    text = " ".join((row["title"], row["description"]))
    if not (TEXAS.search(text) and TEACHER.search(text)):
        return None
    if SHORTAGE_RULE.search(text):
        return SHORTAGE_STAFFING
    if PAY_OTHER_RULE.search(text):
        return PAY_CERTIFICATION_OTHER
    return None


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Rule-based selection from monthly search results.")
    parser.add_argument("--results", required=True, type=Path, help="search_results.jsonl")
    parser.add_argument("--existing", required=True, type=Path, help="current video list JSON")
    parser.add_argument("--out-dir", required=True, type=Path)
    args = parser.parse_args(argv)

    existing = {v["video_id"]: v for v in cj.load_videos(args.existing)}
    sample: dict[str, dict] = {}
    per_month: dict[str, dict] = {}
    for line in args.results.read_text(encoding="utf-8").splitlines():
        row = json.loads(line)
        month = row["month"]
        stats = per_month.setdefault(month, {"page1_results": 0, "passing": 0,
                                             SHORTAGE_STAFFING: 0, PAY_CERTIFICATION_OTHER: 0})
        if row["page"] != 1:
            continue  # page 1 only: the same depth for every month
        stats["page1_results"] += 1
        group = classify(row)
        if group is None or row["video_id"] in sample:
            continue
        sample[row["video_id"]] = {"video_id": row["video_id"], "even_sample_month": month, "topic_group": group,
                                   "title": row["title"], "channel_title": row["channel_title"]}
        stats["passing"] += 1
        stats[group] += 1

    new = [{"video_id": vid, "topic_group": s["topic_group"]} for vid, s in sample.items() if vid not in existing]
    args.out_dir.mkdir(parents=True, exist_ok=True)
    ordered = sorted(sample.values(), key=lambda s: (s["even_sample_month"], s["video_id"]))
    cj.write_text_atomic(args.out_dir / "even_sample.json", json.dumps(ordered, ensure_ascii=False, indent=1) + "\n")
    cj.write_text_atomic(args.out_dir / "candidates_new.json", json.dumps(sorted(new, key=lambda c: c["video_id"]), indent=1) + "\n")
    report = {
        "months": len(per_month),
        "even_sample_videos": len(sample),
        "even_sample_already_in_list": len(sample) - len(new),
        "even_sample_new": len(new),
        "per_month": dict(sorted(per_month.items())),
        "rules": {"texas": TEXAS.pattern, "teacher": TEACHER.pattern,
                  SHORTAGE_STAFFING: SHORTAGE_RULE.pattern, PAY_CERTIFICATION_OTHER: PAY_OTHER_RULE.pattern},
    }
    cj.write_text_atomic(args.out_dir / "selection_report.json", json.dumps(report, indent=1) + "\n")
    print(json.dumps({k: v for k, v in report.items() if k not in ("per_month", "rules")}, indent=1))
    return 0


if __name__ == "__main__":
    sys.exit(main())
