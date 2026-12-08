# YouTube comments on the Texas teacher shortage, Aug 2019 - May 2024

Public YouTube comments and replies on videos about the Texas teacher workforce,
with every comment linked to the video it came from. Collected on 2026-12-06 with
the YouTube Data API v3.

## What is in this folder

```
README.md                 this file
data/                     FINAL DATA
  dataset.json            videos, each with its comments, each with its replies
  comments.jsonl          the same comments flattened, one per line (easiest for analysis)
  videos.json             the 442 videos with metadata, topic group, even-sample flag
  DATA_DICTIONARY.md      every field explained, including our two own labels
explorer/                 FINAL RESULTS VIEWER
  index.html              open this in a browser (works offline)
methodology/              HOW IT WAS MADE (not needed to use the data)
  METHODOLOGY.md          how videos were found, selected and collected, plus limitations
  scripts/                the code that produced the data
  intermediate/           working files the scripts produced and consumed
  logs/                   log of the comment collection run
```

## Quick start

- **Look around:** open `explorer/index.html`. It shows counts and distributions
  with filters, and needs no install or internet.
- **Analyze:** load `data/comments.jsonl` (one JSON object per line). Each row has
  the video ID, video title, the comment, its date, likes, and whether it is a reply.
  Join to `data/videos.json` on `video_id` for topic group, even-sample flag, views and more.

## At a glance

| | |
|---|---|
| Videos | 442 (424 collected, 18 with comments disabled; 135 collected videos have no comments) |
| Comments and replies | 21,724 (14,039 top-level comments, 7,685 replies) |
| Comment dates | 2019 to 2026; 17,955 rows fall inside Aug 2019 - May 2024 |
| Video publish dates | 2019-08 to 2024-05 |
| Even-sample subset | 382 videos, 18,232 rows (`in_even_sample` is true) |

For every collected video, the number of rows matches the comment count YouTube
reports for that video, so the collection is complete for what the API exposes.

## Using the data well

- **Filter to the study window yourself.** All comments are included, including
  comments written after May 2024 on videos published in range. Filter on the
  comment's `published_at`.
- **Choose how strict to be on topic.** Each video has a `topic_group`:
  `shortage_staffing` (about shortages, vacancies, quitting, staffing; 349 videos) or
  `pay_certification_other` (about pay, certification, pensions, four-day weeks,
  unions; 93 videos). These are our own keyword-based labels, not a validated
  classification. See `data/DATA_DICTIONARY.md` for definitions, examples and how
  reliable they are.
- **Use the even sample for comparisons over time.** Videos with `in_even_sample`
  true came from the same search run for every month, so months are treated alike.
  Videos with it false came only from earlier manual searches and are not evenly
  sampled.
- **Expect heavy concentration.** Three videos hold 69% of all rows. Analyses that
  count every comment equally will mostly reflect those videos.

## Main limitations

The video list comes from search, so it is a sample and not a census of every
relevant video. The topic groups are our own keyword-based labels and some videos
in both groups are only loosely on topic (about 1 in 6 in a spot check of rule-selected
videos). Early years (before 2022) have few comments. Details are in
`methodology/METHODOLOGY.md`.

## Privacy

The data contains public commenters' display names and channel IDs. Handle it
according to your institution's data-handling and ethics requirements, and check
the YouTube API Services Terms for limits on storing and sharing API data. The
explorer contains no comment text or commenter names.
