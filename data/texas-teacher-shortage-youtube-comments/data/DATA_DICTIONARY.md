# Data dictionary

## Two labels we created: topic group and even sample

Two fields in this dataset are our own constructions, not categories from YouTube
or from any standard. They are defined here and in the explorer's "What these
terms mean" panel.

### `topic_group`: what a video is mostly about

Every video is placed in exactly one of two groups, using words in its title and
description. This is a convenience for filtering, not a validated classification.

| Value | Meaning | Videos |
|---|---|---|
| `shortage_staffing` | Mentions a shortage, vacancies, quitting or leaving, resignations, attrition, retention, staffing, substitutes, a task force, recruiting or hiring, or uncertified teachers | 349 |
| `pay_certification_other` | Mentions pay, salary or raises, certification, pensions or retirement, four-day weeks, or unions, and (by the rule) none of the shortage words above | 93 |

Examples, from the data:

- `shortage_staffing`: "Texas lawmakers addressing teacher shortage"; "Task force to
  address teacher staffing shortage in Texas"; "Austin ISD to hold career fair to
  fill over 200 teaching vacancies".
- `pay_certification_other`: "Texas lawmakers propose $15,000 raise for teachers";
  "Inflation hurting pensions for Texas teachers"; "Bill introduced to raise Texas
  teacher pay to minimum $70,000".

**How the group was assigned.** Two ways, depending on how the video was found:

- 182 videos came from early manual searches. I read their titles and put each
  in a group by hand. (For the first 125, I did not assign groups individually:
  they were all placed in `shortage_staffing` because they were chosen for
  shortage topics. The other 57 were assigned one by one.)
- The other 260 videos came from the monthly search and were placed by the
  keyword rule in `methodology/scripts/select_candidates.py`. The exact keyword
  patterns are in `methodology/intermediate/selection_report.json`.

**How reliable it is.** Not validated against an independent reader.

- For the 182 hand-labeled videos, applying the keyword rule gives the same group
  for 164 (90%). This is only a consistency check, because I wrote the rule after
  seeing similar titles. It disagrees in both directions: for example, "Fort
  Worth ISD turns to hiring non-certified educators amid teacher shortage" was
  hand-labeled `pay_certification_other` although its title says "shortage",
  while the rule cannot label "Teachers leave Texas classrooms at record numbers"
  at all (a hand label placed it in `shortage_staffing`).
- In a spot check of 30 randomly chosen videos picked by the rule, about 25 were
  clearly about the Texas teacher workforce. The rest were loosely related or
  off topic. One known example: "K-12 Workgroup Meeting: Skilled Trades"
  (`5hJPllE_ENE`) has a title that does not suggest the teacher workforce.
- A video appears in only one group even if it covers both topics.

Treat the group as a rough filter, and read titles before relying on it.

### `in_even_sample`: whether the video came from the same search every month

`true` for 382 videos, `false` for 60.

- **`true`:** the video appeared in the top 50 results of the search "Texas teacher
  shortage" for some month from Aug 2019 to May 2024, and passed the keyword rule.
  Every one of the 58 months got the same search at the same depth, so these
  videos are the fairest basis for comparing months or years. `even_sample_month`
  says which month's search produced the video.
- **`false`:** the video came only from the early manual searches. Those searches
  were not run the same way for every month, so these videos are not evenly
  sampled.

The even sample is even in effort, not in outcome. The number of videos still
differs by month because YouTube has more Texas shortage videos in some months.
Details are in `methodology/METHODOLOGY.md`.

## `data/comments.jsonl`

One JSON object per line. Comments and replies are both rows. Rows are ordered by
video publish date, then comment time, with replies directly after their parent.

| Field | Meaning |
|---|---|
| `video_id` | YouTube video ID. Join key to `videos.json`. Watch at `https://www.youtube.com/watch?v=<video_id>` |
| `video_title`, `video_channel`, `video_published_at` | Copied from the video record |
| `video_topic_group` | The video's `topic_group` (see above) |
| `thread_id` | ID of the top-level comment that starts the thread. Replies share their parent's `thread_id` |
| `comment_id` | ID of this comment or reply |
| `parent_id` | `comment_id` of the parent for a reply; null for a top-level comment |
| `is_reply` | `true` for a reply, `false` for a top-level comment |
| `author_display_name`, `author_channel_id` | The commenter's public name and channel ID |
| `text` | Comment text as plain text |
| `like_count` | Likes on the comment at collection time |
| `published_at`, `updated_at` | When the comment was posted and last edited (UTC) |
| `thread_reply_count` | Number of replies in the thread, as reported by YouTube |

Rows do not carry `in_even_sample`. To filter to the even sample, join to
`videos.json` on `video_id`.

## `data/dataset.json`

`{"summary": {...}, "videos": [...]}`. The same data, nested. Each video has:

| Field | Meaning |
|---|---|
| `video_id`, `url`, `title`, `channel_title`, `published_at` | Basic video metadata |
| `topic_group` | `shortage_staffing` or `pay_certification_other` (see above) |
| `in_even_sample` | `true` or `false` (see above) |
| `even_sample_month` | The search month (`YYYY-MM`) that produced the video, for even-sample videos; empty otherwise |
| `view_count`, `comment_count_reported` | YouTube's counts on the collection date. `comment_count_reported` includes replies; it is 0 or missing for videos with comments disabled |
| `duration` | ISO 8601 duration, e.g. `PT1M38S` |
| `language` | Language tag from YouTube: `en` or `en-US` for 441 videos, `zxx` (no spoken language) for one |
| `collection_status` | `ok` or `comments_disabled` for every video here (the scripts can also record `video_not_found`, `partial`, `api_error`) |
| `collection_detail` | Notes for any non-`ok` status |
| `top_level_comment_count`, `reply_count` | Counts collected |
| `comments` | List of top-level comments, each with a `replies` list |

Each comment in `comments` has `comment_id`, `video_id`, `parent_id` (null for
top-level), `author_display_name`, `author_channel_id`, `text`, `like_count`,
`published_at`, `updated_at`, `reply_count_reported`, and `replies`. Replies
have the same fields without `replies`.

## `data/videos.json`

A list of the 442 video records without comments. Fields: `video_id`, `title`,
`channel_title`, `published_at`, `topic_group`, `in_even_sample`,
`even_sample_month`, `view_count`, `comment_count_reported`, `duration`,
`language`. It leaves out the collection fields (`url`, `collection_status`,
`collection_detail`, the collected counts) and `comments`, which are only in
`dataset.json`.
