# Methodology

How the videos were found, selected and collected, and what that means for using
the data. Nothing here is needed just to use the data.

## Overview

1. **Seed list.** 182 videos found with earlier, manually reviewed YouTube
   searches. Shipped as `intermediate/seed_videos.json`.
2. **Uniform monthly search.** The same search for each of the 58 months from
   Aug 2019 to May 2024. This produces the **even sample**.
3. **Rule-based selection.** A fixed keyword rule picks relevant videos from each
   month's results.
4. **Verification.** Each selected video's metadata was fetched from the API and
   filtered (public, in the date window, English).
5. **Comment collection.** All top-level comments and all replies for every video.

The final list is the seed list plus the rule-selected videos: 442 videos.

## 1. Seed list

Before the monthly search, videos were found with searches on the phrases "Texas
teacher shortage", "Texas teachers leaving profession", "Texas teachers
quitting", "Texas teacher pay", "Texas substitute teacher shortage", "Texas
schools teacher vacancies" and "Texas uncertified teachers", over date windows
inside Aug 2019 to May 2024, ordered by relevance or by view count. I read the
results and kept Texas-focused videos about the teacher workforce, assigning each
a `shortage_staffing` or `pay_certification_other` topic group by hand (the first
125 were all given `shortage_staffing` because they were chosen for shortage
topics). The groups are defined in `data/DATA_DICTIONARY.md`. Those raw search
results were not saved as
files; only the resulting list is kept.

## 2. Uniform monthly search (the even sample)

- Query: "Texas teacher shortage". Region US, English relevance, ordered by
  relevance.
- One search per month, 58 months (2019-08 to 2024-05), **page 1 only: the top 50
  results**. Every month gets the same effort. From Nov 2023 YouTube returned
  fewer than 50 results per month (15 to 33), so those months are shallower.
- All results are in `intermediate/search_results.jsonl`. It also contains 14
  extra second pages that were fetched for busy months. They were chosen by a
  rule that favored busy months, so they are tagged `page: 2` and excluded from
  the even sample.

## 3. Selection rule

`scripts/select_candidates.py` applies one rule to every month's page 1. A video
passes if its title or description (channel names are ignored):

1. mentions Texas (the state, a Texas city, an ISD, TEA, the governor and similar),
2. mentions teachers, educators or substitutes, and
3. matches a topic pattern, which also sets its topic group. Shortage-type terms
   (shortage, vacancies, quitting, resignations, retention, staffing,
   substitutes, task force, recruiting, uncertified) make it `shortage_staffing`.
   Pay, salary, certification, pension, four-day-week or union terms, with no
   shortage-type term, make it `pay_certification_other`.

The exact patterns are in `intermediate/selection_report.json`. 382 videos pass;
they have `in_even_sample: true` in `data/videos.json`. 122 of them were already in
the seed list and 260 were new. The remaining 60 videos in the final list came
from the seed list only and have `in_even_sample: false`.

## 4. Verification

`scripts/build_video_list.py` fetched each video's title, channel, publish date,
language tag, view count and reported comment count. Videos were kept if public,
published 2019-08-01 to 2024-05-31, and not tagged with a non-English language
(tags `zxx` and `und` do not count against a video). Nothing was dropped at this
stage: all 442 passed. All are tagged English except one tagged `zxx`.

## 5. Comment collection

`scripts/collect_comments_json.py` fetched all top-level comments and all replies
as plain text, with no date filter. The log is in `logs/collection_run.log`.

**Completeness check.** For every collected video, the number of rows (comments
plus replies) equals the comment count YouTube reports for the video.

## Coverage over time

Video publish period, with the number of videos and comment rows:

| Period | Videos | Rows |
|---|---|---|
| 2019 H2 | 10 | 239 |
| 2020 H1 | 4 | 1 |
| 2020 H2 | 28 | 264 |
| 2021 H1 | 21 | 50 |
| 2021 H2 | 28 | 135 |
| 2022 H1 | 103 | 1,720 |
| 2022 H2 | 79 | 2,296 |
| 2023 H1 | 84 | 731 |
| 2023 H2 | 64 | 15,475 |
| 2024 H1 (to May) | 21 | 813 |

No video passes the rule in Dec 2019 to Mar 2020, May to Jun 2020, and (apart from
one each) Nov to Dec 2022. The number of Texas shortage videos genuinely varies by
month, and YouTube returns what it ranks highest.

## Limitations

- **Not a census.** One query, 50 results per month, plus the seed list. Relevant
  videos that rank lower or use other wording are missed.
- **Selection precision is about 85%.** In a random sample of 30 rule-selected
  videos, about 25 were clearly on topic. The rest were Texas teacher stories not
  centered on a shortage. The rule uses keywords, not understanding.
- **Topic groups are our own labels.** They are not validated against an
  independent reader. For the 182 hand-labeled seed videos the keyword rule agrees
  with the hand label for 90%, which is only a consistency check because the rule
  was written after seeing similar titles. Seed-list videos carry hand-assigned
  groups; videos that came only from the monthly search carry the rule's group.
  See `data/DATA_DICTIONARY.md`.
- **Heavy concentration.** Three videos hold 69% of all rows: `BIMI8H4SmQM`
  (10,162) and `tL0iV8gRwyk` (2,838), both CBS Texas "Why are Texas teachers
  quitting...", and `T15cyVnMXhc` (1,979, an ABC13 Houston story about a teacher
  resigning for a higher salary).
- **Thin early years.** Only 595 rows have comment dates before 2022.
- **Snapshot.** Like counts, reply counts and view counts are as of 2026-12-06.
  Deleted comments, held-for-review comments, and comments on disabled videos are
  not available through the API.
- **Comments are not screened.** Off-topic, spam and non-English comments are
  included as posted.

## Reproducing

You need a YouTube Data API v3 key in the environment variable `YOUTUBE_API_KEY`.
The scripts use only the Python standard library. Run from the root of this
folder. Write to a new folder (`rerun/`) so the shipped data is not overwritten.

    python3 methodology/scripts/search_videos.py --query "Texas teacher shortage" \
        --start 2019-08 --end 2024-05 --out-dir rerun/search \
        --exclude methodology/intermediate/seed_videos.json --max-pages 1 --max-units 6000
    python3 methodology/scripts/select_candidates.py --results rerun/search/search_results.jsonl \
        --existing methodology/intermediate/seed_videos.json --out-dir rerun/search
    python3 methodology/scripts/build_video_list.py --existing methodology/intermediate/seed_videos.json \
        --candidates rerun/search/candidates_new.json --even-sample rerun/search/even_sample.json \
        --out rerun/videos.json --report rerun/video_list_report.json
    python3 methodology/scripts/collect_comments_json.py --videos rerun/videos.json --out-dir rerun/data
    python3 methodology/scripts/build_explorer_data.py --dataset rerun/data/dataset.json --out rerun/explorer_data.js

Search results change over time, so a rerun will not return exactly the same
videos or comments. A search costs 100 API quota units per call; the 58 monthly
searches cost about 5,800 units (the original run also fetched the 14 extra
second pages, another 1,400), and the metadata and comment collection about 900.
The default daily quota is 10,000 units.

## What the folders hold

- `scripts/`: the code. `search_videos.py`, `select_candidates.py`,
  `build_video_list.py`, `collect_comments_json.py` and `build_explorer_data.py`.
- `intermediate/`: `seed_videos.json` (the seed list), `search_results.jsonl` (all
  monthly search results), `even_sample.json` (videos passing the rule),
  `candidates_new.json` (even-sample videos not in the seed list),
  `selection_report.json` (per-month counts and the exact rule patterns), and
  `video_list_report.json` (the verification step's counts).
- `logs/collection_run.log`: the comment collection log. Its final line refers
  to an earlier working-folder name; the files it names are in `data/`.
