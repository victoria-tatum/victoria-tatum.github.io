## EPPS 6302 Assignment 7: YouTube API, 2026 US midterm elections
## Follows YouTubeAPI02_usmidtermelections.R. API key only (no OAuth).
## data/youtube/        raw results and comments (gitignored, delete within 30 days)
## files/assign07/      quota table, logs, manifests, aggregate tables (posted)
## files/assign07_figs/ plots (posted)
## API calls are cached in data/youtube/; set REFRESH <- TRUE to collect again.

library(tuber)
library(tidyverse)
library(quanteda)
library(quanteda.textstats)
library(quanteda.textplots)
library(httr2)
library(jsonlite)

stopifnot(nzchar(Sys.getenv("YOUTUBE_KEY")))
if (!interactive()) pdf(NULL)

REFRESH  <- FALSE
dir_raw  <- "data/youtube"
dir_post <- "files/assign07"
fig_dir  <- "files/assign07_figs"
for (d in c(dir_raw, dir_post, fig_dir)) dir.create(d, recursive = TRUE, showWarnings = FALSE)

## Run an API call once and save the result
cached <- function(name, expr) {
  f <- file.path(dir_raw, paste0(name, ".rds"))
  if (!REFRESH && file.exists(f)) return(read_rds(f))
  out <- expr
  write_rds(out, f)
  out
}

serif_style <- theme(text = element_text(family = "serif"),
                     plot.title = element_text(family = "serif", face = "bold"),
                     plot.title.position = "plot",
                     plot.caption.position = "plot")

save_plot <- function(p, name, w = 8, h = 6) {
  if (!is.null(p$labels$title))    p$labels$title    <- str_wrap(p$labels$title, 55)
  if (!is.null(p$labels$subtitle)) p$labels$subtitle <- str_wrap(p$labels$subtitle, 75)
  p <- p + serif_style
  for (i in seq_along(p$layers)) {
    if (inherits(p$layers[[i]]$geom, c("GeomText", "GeomLabel")))
      p$layers[[i]]$aes_params$family <- "serif"
  }
  print(p)
  ggsave(file.path(fig_dir, paste0(name, ".png")), p, width = w, height = h,
         dpi = 150, bg = "white")
}

## Collection settings
TERM          <- "US midterm election"
ELECTION_DAY  <- as.Date("2026-11-03")
PRE_AFTER     <- "2026-09-01T00:00:00Z"
PRE_BEFORE    <- "2026-10-28T00:00:00Z"
POST_AFTER    <- "2026-11-04T00:00:00Z"
POST_BEFORE   <- format(Sys.Date() + 1, "%Y-%m-%dT00:00:00Z")
N_SEARCH      <- 100
CHANNELS      <- c("NBC News" = "UCeY0bbntWzzVIaj2z3QigXg",   # national network
                   "Fox News" = "UCXIJgqnII2ZOINSWNOGFThA",   # cable news
                   "BBC News" = "UC16niRr50-MSBwiO3YDb3RA")   # international broadcaster
UPLOADS_MAX   <- c("NBC News" = 7000, "Fox News" = 7000, "BBC News" = 3000)
TITLE_PATTERN <- regex(paste("midterm", "election", "senate", "house race", "ballot",
                             "\\bvot(e|er|ers|ing)\\b", "polls?\\b", "governor",
                             "congress", "gop", "democrats?\\b", "republicans?\\b",
                             sep = "|"), ignore_case = TRUE)
VIDS_PER_CHAN <- 4
COMMENT_CAP   <- 300


## ---- 2a. Quota plan -------------------------------------------------------
## 100 search calls/day; 10,000 units/day for everything else.
quota_plan <- tribble(
  ~step, ~call, ~pages, ~search_calls, ~units,
  "2b pre: search, relevance",            "search.list",        2, 2, 0,
  "2b pre: search, viewCount",            "search.list",        2, 2, 0,
  "2b/4 pre: stats for search results",   "videos.list",        4, 0, 4,
  "2c: channel details (3 channels)",     "channels.list",      1, 0, 1,
  "2c: uploads back to 1 Sep (NBC)",      "playlistItems.list", 140, 0, 140,
  "2c: uploads back to 1 Sep (Fox)",      "playlistItems.list", 140, 0, 140,
  "2c: uploads back to 1 Sep (BBC)",      "playlistItems.list", 60, 0, 60,
  "2c: stats for title-matched videos",   "videos.list",        20, 0, 20,
  "2d pre: comments, 12 videos x <=300",  "commentThreads + comments.list", 72, 0, 72,
  "2e post: search, relevance",           "search.list",        2, 2, 0,
  "2e post: search, viewCount",           "search.list",        2, 2, 0,
  "2e post: stats for search results",    "videos.list",        4, 0, 4,
  "2e post: comments, 12 videos x <=300", "commentThreads + comments.list", 72, 0, 72,
  "Optional 8: httr2 rerun of one page",  "commentThreads.list", 1, 0, 1
)
quota_plan |> summarise(search_calls = sum(search_calls), units = sum(units))
write_csv(quota_plan, file.path(dir_post, "quota_plan.csv"))


## ---- 2b. Search, two orders -----------------------------------------------
search_twice <- function(after, before, tag) {
  list(
    relevance = cached(paste0("search_", tag, "_relevance"),
                       yt_search(term = TERM, published_after = after,
                                 published_before = before, order = "relevance",
                                 max_results = N_SEARCH)),
    viewCount = cached(paste0("search_", tag, "_viewcount"),
                       yt_search(term = TERM, published_after = after,
                                 published_before = before, order = "viewCount",
                                 max_results = N_SEARCH)))
}

describe_search <- function(s, tag) {
  map2(s, names(s), \(x, ord) tibble(
    period = tag, order = ord,
    total_results_reported = attr(x, "total_results") %||% NA_integer_,
    rows_returned = nrow(x),
    duplicated_rows = sum(duplicated(x$video_id)),
    unique_videos = n_distinct(x$video_id))) |>
    list_rbind() |>
    mutate(overlap_both_orders = length(intersect(s$relevance$video_id,
                                                  s$viewCount$video_id)))
}

pre_raw <- search_twice(PRE_AFTER, PRE_BEFORE, "pre")
pre <- map(pre_raw, \(x) distinct(x, video_id, .keep_all = TRUE))


## ---- Video statistics -----------------------------------------------------
video_stats <- function(ids, name) {
  cached(name, get_video_stats(unique(ids)) |> as_tibble())
}
pre_stats <- video_stats(c(pre$relevance$video_id, pre$viewCount$video_id), "stats_pre")


## ---- 2c. Channel uploads --------------------------------------------------
chan_details <- cached("channel_details", get_channel_details(channel_ids = unname(CHANNELS)))

uploads <- imap(CHANNELS, \(id, nm)
  cached(paste0("uploads_", make.names(nm)),
         list_channel_videos(id, max_results = UPLOADS_MAX[[nm]])) |>
    as_tibble() |>
    mutate(channel = nm, date = as.Date(video_published_at)) |>
    arrange(desc(video_published_at)) |>
    mutate(rank = row_number())) |>
  list_rbind()

## Units needed to reach 1 September (50 videos per unit)
uploads_reach <- uploads |>
  group_by(channel) |>
  summarise(videos_listed = n(),
            oldest = min(date, na.rm = TRUE),
            reached_1_sep = oldest < as.Date("2026-09-01"),
            rank_first_before_sep = suppressWarnings(min(rank[date < as.Date("2026-09-01")])),
            units_to_1_sep = ceiling(rank_first_before_sep / 50),
            units_spent = ceiling(videos_listed / 50),
            videos_per_day = round(sum(date >= as.Date("2026-09-01")) /
                                   as.numeric(Sys.Date() - as.Date("2026-09-01")), 1))

chan_window <- uploads |>
  filter(date >= as.Date("2026-09-01")) |>
  mutate(match = str_detect(title, TITLE_PATTERN),
         period = case_when(date <= as.Date("2026-10-27") ~ "pre",
                            date >= as.Date("2026-11-04") ~ "post",
                            TRUE ~ "election week"))

## 20 kept and 20 dropped titles per channel
set.seed(6302)
title_check <- chan_window |>
  group_by(channel, match) |>
  slice_sample(n = 20) |>
  ungroup() |>
  transmute(channel, kept = match, date, title)
write_csv(title_check, file.path(dir_post, "title_filter_check.csv"))

matched <- chan_window |> filter(match, period != "election week")
chan_stats <- video_stats(matched$video_id, "stats_channel_matched")

chan_videos <- matched |>
  select(video_id, channel, period, date, title) |>
  left_join(chan_stats |> select(video_id, view_count, comment_count),
            by = "video_id", relationship = "one-to-one")

## Did the channel route find videos the search missed?
search_ids_pre <- union(pre$relevance$video_id, pre$viewCount$video_id)
channel_vs_search <- chan_videos |>
  filter(period == "pre") |>
  group_by(channel) |>
  summarise(title_matched_pre = n(),
            also_in_search = sum(video_id %in% search_ids_pre),
            missed_by_search = sum(!video_id %in% search_ids_pre))


## ---- 2e. After Election Day -----------------------------------------------
post_raw <- search_twice(POST_AFTER, POST_BEFORE, "post")
post <- map(post_raw, \(x) distinct(x, video_id, .keep_all = TRUE))
post_stats <- video_stats(c(post$relevance$video_id, post$viewCount$video_id), "stats_post")

## Describe the lists before removing duplicates
search_summary <- bind_rows(describe_search(pre_raw, "pre"), describe_search(post_raw, "post"))
write_csv(search_summary, file.path(dir_post, "search_summary.csv"))

## Top channels in each list
search_channels <- list(pre = pre, post = post) |>
  imap(\(s, p) imap(s, \(x, o) count(x, channel_title, name = "videos") |>
                      mutate(period = p, order = o)) |> list_rbind()) |>
  list_rbind() |>
  group_by(period, order) |>
  slice_max(videos, n = 8, with_ties = FALSE) |>
  ungroup()
write_csv(search_channels, file.path(dir_post, "search_top_channels.csv"))


## ---- 2d. Comments ---------------------------------------------------------
collect_comments <- function(video_id, n_max = COMMENT_CAP) {
  status <- "ok"
  out <- tryCatch(
    withCallingHandlers(
      get_all_comments(video_id, max_results = n_max),
      tuber_comments_disabled = function(w) {
        status <<- "disabled"; invokeRestart("muffleWarning")
      },
      tuber_no_comments = function(w) {
        if (status == "ok") status <<- "none"; invokeRestart("muffleWarning")
      }),
    error = function(e) e)
  Sys.sleep(1)
  if (inherits(out, "error")) {
    return(list(data = NULL,
                log  = tibble(video_id, status = "error", n_received = 0L,
                              message = conditionMessage(out))))
  }
  list(data = as_tibble(out),
       log  = tibble(video_id, status, n_received = nrow(out), message = NA_character_))
}

## The title filter also keeps foreign elections, so comment videos use a
## narrower US filter plus titles excluded after reading.
TARGET_PATTERN <- regex(paste("midterm", "us election", "congress", "senate", "governor",
                              "\\bgop\\b", "\\bdems?\\b", "republican", "democrat",
                              "blue wave", "landslide", "ballot", "\\bvoters\\b", sep = "|"),
                        ignore_case = TRUE)
EXCLUDE <- tribble(
  ~video_id,     ~reason,
  "QOohGyMfHSc", "Spanish election",
  "ppauFjHWncY", "Spanish election",
  "qLXSvxal-m4", "Israeli election",
  "bIxzBfzVv5A", "Israeli election",
  "8nWECs7q4pc", "Serbian election",
  "BOghTHbXDCI", "UK local vote",
  "u7nDEw8966c", "Russian election",
  "sYAtX6IeT1E", "Canadian referendum",
  "5XeU2UHoiwM", "German election",
  "wiBSDYDK2Uc", "Brazilian election",
  "TAQkog2vSw4", "Omar biography story, not the campaign",
  "MQimBC-531s", "Epstein files bill, not the campaign",
  "C69JWy33eHw", "Orange County airport vote, not the campaign",
  "DXCWxTmEAOE", "Hegseth impeachment, not the campaign",
  "THx0XXBQUkg", "Omar investigation story, not the campaign",
  "jcTP7vniE-Y", "Epstein investigation, not the campaign",
  "mrcAfS6S1G0", "Epstein investigation, not the campaign",
  "eXvBdW6GFDU", "economy interview; title does not mention the election",
  "IeP_YiNQ4M4", "hearing dispute, not the campaign",
  "nPIFliBJgpg", "press access, not the campaign",
  "C7APVusA9zM", "post-election ad controversy, not the results")
write_csv(EXCLUDE, file.path(dir_post, "comment_target_exclusions.csv"))

## Most-commented videos per channel and period
targets <- chan_videos |>
  filter(str_detect(title, TARGET_PATTERN), !video_id %in% EXCLUDE$video_id) |>
  group_by(channel, period) |>
  slice_max(coalesce(comment_count, -1), n = VIDS_PER_CHAN, with_ties = FALSE) |>
  ungroup()

## One cache file per video
collect_cached <- function(v) {
  f <- file.path(dir_raw, "comments", paste0(v, ".rds"))
  dir.create(dirname(f), showWarnings = FALSE)
  if (!REFRESH && file.exists(f)) return(read_rds(f))
  r <- collect_comments(v)
  r$log$collected_at <- format(Sys.time(), tz = "UTC", usetz = TRUE)
  write_rds(r, f)
  r
}

run_period <- function(p) {
  tg   <- targets |> filter(period == p)
  runs <- map(tg$video_id, collect_cached, .progress = TRUE)
  log <- map(runs, "log") |> list_rbind() |>
    left_join(tg |> select(video_id, channel, period, comment_count),
              by = "video_id", relationship = "one-to-one") |>
    rename(n_reported = comment_count)
  ## Replies come back without a video_id, so add it
  comments <- map2(runs, tg$video_id, \(r, v) {
    if (is.null(r$data) || nrow(r$data) == 0) return(NULL)
    mutate(r$data, video_id = v)
  }) |> list_rbind()
  list(log = log, comments = comments, targets = tg)
}

pre_c  <- run_period("pre")
post_c <- run_period("post")

collection_log <- bind_rows(pre_c$log, post_c$log) |>
  relocate(channel, period, video_id, status, n_reported, n_received)
write_csv(collection_log, file.path(dir_post, "collection_log.csv"))

## Manifests, one per period
write_manifest <- function(p, after, before, s, res) {
  collected <- max(res$log$collected_at)
  m <- list(
    source       = "YouTube Data API v3 via tuber",
    tuber        = as.character(packageVersion("tuber")),
    credential   = "API key (public data only); key read from YOUTUBE_KEY, not stored",
    permission   = "YouTube API Services Terms and Developer Policies; non-authorized data, kept <= 30 days (III.E.4); no scraping (III.E.6)",
    period       = p,
    collected_at = collected,
    search       = list(term = TERM,
                        orders = c("relevance", "viewCount"),
                        published_after = after, published_before = before,
                        max_results = N_SEARCH,
                        returned = map_int(s, nrow),
                        total_reported = map(s, \(x) attr(x, "total_results")),
                        duplicates_dropped = map(s, \(x) sum(duplicated(x$video_id)))),
    channels     = as.list(CHANNELS),
    channel_route = "list_channel_videos() (uploads playlist), newest first, until before 1 Sep 2026",
    title_filter = as.character(TITLE_PATTERN),
    target_filter = as.character(TARGET_PATTERN),
    excluded_on_reading = EXCLUDE$video_id,
    selection    = sprintf("Per channel: the %d US-midterm videos (both filters, minus exclusions) with most reported comments, published %s",
                           VIDS_PER_CHAN, if (p == "pre") "1 Sep - 27 Oct 2026" else "4 Nov 2026 - collection day"),
    comment_cap  = COMMENT_CAP,
    n_videos     = nrow(res$targets),
    n_comments   = nrow(res$comments),
    retention    = "Delete data/youtube/ within 30 days (YouTube API Developer Policies III.E.4)",
    delete_by    = format(as.Date(substr(collected, 1, 10)) + 30)
  )
  write_json(m, file.path(dir_post, paste0("manifest_", p, ".json")),
             auto_unbox = TRUE, pretty = TRUE)
  m
}
man_pre  <- write_manifest("pre",  PRE_AFTER,  PRE_BEFORE,  pre_raw,  pre_c)
man_post <- write_manifest("post", POST_AFTER, POST_BEFORE, post_raw, post_c)

## Check: search term recorded exactly, key not present
for (f in list.files(dir_post, "^manifest_", full.names = TRUE)) {
  txt <- paste(readLines(f), collapse = "\n")
  stopifnot(grepl(TERM, txt, fixed = TRUE),
            !grepl(Sys.getenv("YOUTUBE_KEY"), txt, fixed = TRUE))
}

## Channel and selection tables
write_csv(uploads_reach, file.path(dir_post, "channel_uploads_reach.csv"))
write_csv(channel_vs_search, file.path(dir_post, "channel_vs_search.csv"))
write_csv(chan_details |> as_tibble() |>
            select(channel_id, title, country, subscriber_count, video_count, view_count),
          file.path(dir_post, "channel_details.csv"))
write_csv(targets |> select(channel, period, date, video_id, title, view_count, comment_count),
          file.path(dir_post, "comment_targets.csv"))
chan_window |> count(channel, period, match) |>
  write_csv(file.path(dir_post, "title_filter_counts.csv"))


## ---- 3a. Describe the collection ------------------------------------------
comments <- bind_rows(pre_c$comments, post_c$comments) |>
  distinct(comment_id, .keep_all = TRUE) |>
  left_join(targets |> distinct(video_id, .keep_all = TRUE) |>
              select(video_id, channel, video_period = period, video_title = title),
            by = "video_id", relationship = "many-to-one") |>
  mutate(is_reply = !is.na(parent_id),
         date     = as.Date(published_at),
         period   = factor(if_else(date <= ELECTION_DAY, "before", "after"),
                           levels = c("before", "after")))
stopifnot(!anyNA(comments$channel))

## i. Received vs. reported
per_video <- collection_log |>
  left_join(comments |> count(video_id, is_reply) |>
              pivot_wider(names_from = is_reply, values_from = n,
                          names_prefix = "reply_", values_fill = 0),
            by = "video_id", relationship = "one-to-one") |>
  transmute(channel, period, video_id, status, n_reported, n_received,
            top_level = reply_FALSE, replies = reply_TRUE,
            share_received = round(n_received / n_reported, 3))
write_csv(per_video, file.path(dir_post, "comments_received_vs_reported.csv"))

p_recv <- per_video |>
  mutate(video = fct_reorder(video_id, n_reported),
         period = factor(period, c("pre", "post"),
                         c("Published 1 Sep-27 Oct", "Published 4 Nov-14 Dec"))) |>
  pivot_longer(c(n_reported, n_received), names_to = "count", values_to = "n") |>
  mutate(count = recode(count, n_reported = "Reported by YouTube (commentCount)",
                        n_received = "Received (cap 300)")) |>
  ggplot(aes(n, video, fill = count)) +
  geom_col(position = "dodge") +
  facet_grid(channel ~ period, scales = "free_y", space = "free_y") +
  scale_fill_manual(values = c("grey70", "#2b8cbe")) +
  labs(title = "Comments received vs. reported, per video",
       subtitle = "Received comments are capped at 300 per video",
       x = "Comments", y = NULL, fill = NULL) +
  theme_minimal() + theme(legend.position = "bottom")
save_plot(p_recv, "p1_received_vs_reported", h = 7)

## ii. Collection status
status_counts <- collection_log |> count(channel, status)
write_csv(status_counts, file.path(dir_post, "collection_status.csv"))

## iii. Replies and likes
top_share <- function(x, q) { x <- sort(x, decreasing = TRUE); sum(head(x, ceiling(q * length(x)))) / sum(x) }
likes_summary <- comments |>
  group_by(channel) |>
  summarise(comments = n(), share_replies = mean(is_reply),
            share_zero_likes = mean(like_count == 0),
            median_likes = median(like_count), max_likes = max(like_count),
            top1pct_share_of_likes = top_share(like_count, .01)) |>
  bind_rows(comments |> summarise(channel = "All", comments = n(),
                                  share_replies = mean(is_reply),
                                  share_zero_likes = mean(like_count == 0),
                                  median_likes = median(like_count), max_likes = max(like_count),
                                  top1pct_share_of_likes = top_share(like_count, .01))) |>
  mutate(across(where(is.double), \(x) round(x, 3)))
write_csv(likes_summary, file.path(dir_post, "likes_replies_summary.csv"))

lorenz <- function(x) { x <- sort(x, decreasing = TRUE)
  tibble(share_comments = seq_along(x) / length(x), share_likes = cumsum(x) / sum(x)) }
p_likes <- comments |>
  group_by(channel) |> reframe(lorenz(like_count)) |>
  ggplot(aes(share_comments, share_likes, colour = channel)) +
  geom_line(linewidth = 1) +
  geom_abline(linetype = "dashed", colour = "grey60") +
  scale_x_continuous(labels = scales::percent) + scale_y_continuous(labels = scales::percent) +
  labs(title = "Concentration of likes",
       subtitle = "Cumulative share of likes, comments ranked by likes",
       x = "Share of comments (most-liked first)", y = "Share of all likes", colour = NULL) +
  theme_minimal()
save_plot(p_likes, "p2_like_concentration")

## iv. Authorship and exact duplicates (counts only)
author_counts <- comments |> count(channel, author_channel_id, name = "k")
authorship <- author_counts |>
  group_by(channel) |>
  summarise(authors = n(), comments = sum(k),
            top10pct_authors_share = top_share(k, .10),
            authors_with_5plus = sum(k >= 5), max_by_one_author = max(k)) |>
  bind_rows(comments |> count(author_channel_id, name = "k") |>
              summarise(channel = "All", authors = n(), comments = sum(k),
                        top10pct_authors_share = top_share(k, .10),
                        authors_with_5plus = sum(k >= 5), max_by_one_author = max(k))) |>
  mutate(top10pct_authors_share = round(top10pct_authors_share, 3))

dups <- comments |>
  mutate(norm = str_squish(str_to_lower(text_original))) |>
  filter(nchar(norm) >= 10) |>
  group_by(norm) |>
  filter(n() > 1) |>
  summarise(copies = n(), authors = n_distinct(author_channel_id),
            videos = n_distinct(video_id), channels = n_distinct(channel), .groups = "drop")
dup_summary <- tibble(
  duplicated_texts = nrow(dups),
  comments_in_duplicates = sum(dups$copies),
  same_author_repeats = sum(dups$authors == 1),
  across_authors = sum(dups$authors > 1),
  across_videos = sum(dups$videos > 1),
  across_channels = sum(dups$channels > 1))
write_csv(authorship, file.path(dir_post, "authorship_concentration.csv"))
write_csv(dup_summary, file.path(dir_post, "exact_duplicates.csv"))


## ---- 3b. Text analysis ----------------------------------------------------
## Unit: comment. @mentions removed; URLs, emoji and symbols dropped.
corp_yt <- comments |>
  mutate(text = str_remove_all(text_original, "@@?[\\w\\-\\.]+")) |>
  select(comment_id, text, channel_title = channel, video_id, is_reply,
         like_count, date, period, video_period) |>
  corpus(docid_field = "comment_id", text_field = "text")
summary(corp_yt, n = 3)

toks_all <- tokens(corp_yt, remove_punct = TRUE, remove_url = TRUE,
                   remove_symbols = TRUE, remove_numbers = FALSE) |>
  tokens_tolower()

## ii. kwic: 20 random lines per pattern, coded by hand (file stays local)
kw_patterns <- c("democrat*", "republican*", "trump", "vote*", "ballot*")
set.seed(6302)
kw_sample <- map(kw_patterns, \(pt)
  kwic(toks_all, pattern = pt, window = 8) |> as_tibble() |>
    slice_sample(n = 20) |> mutate(pattern = pt)) |>
  list_rbind() |>
  select(pattern, docname, pre, keyword, post)
kw_file <- file.path(dir_raw, "kwic_sample_coded.csv")
if (!file.exists(kw_file)) write_csv(mutate(kw_sample, use = NA_character_), kw_file)
## use = party, candidate, process, grievance or other
kw_coded <- read_csv(kw_file, show_col_types = FALSE)
if (any(!is.na(kw_coded$use))) {
  kwic_tally <- kw_coded |> count(pattern, use) |>
    pivot_wider(names_from = use, values_from = n, values_fill = 0)
  write_csv(kwic_tally, file.path(dir_post, "kwic_tally.csv"))
}

## iii. Phrases: five given, two from the kwic reading
phrases_given <- c("house majority", "senate race", "early voting", "mail in", "election fraud")
phrases_mine  <- c("on the ballot", "vote buying")
toks_yt <- toks_all |>
  tokens_replace(c("5,000", "5000", "5k", "$5,000"), rep("five_thousand_dollars", 4)) |>
  tokens_compound(phrase(c(phrases_given, phrases_mine))) |>
  tokens_keep(pattern = "\\p{L}", valuetype = "regex") |>
  tokens_remove(c(stopwords("en"), "s", "t", "don", "just", "like", "get", "can",
                  "will", "one", "now", "even", "know", "people", "think", "say", "said",
                  "go", "going", "got", "re", "ve", "ll", "m", "d")) |>
  tokens_select(min_nchar = 2)
dfm_yt <- dfm(toks_yt)

phrase_feats <- str_replace_all(c(phrases_given, phrases_mine), " ", "_") |>
  c("five_thousand_dollars")
phrase_counts <- dfm_yt |>
  dfm_match(features = phrase_feats) |>
  dfm_group(groups = interaction(channel_title, period, sep = " | ")) |>
  convert(to = "data.frame") |>
  pivot_longer(-doc_id, names_to = "phrase", values_to = "n") |>
  separate(doc_id, c("channel", "period"), sep = " \\| ")
write_csv(phrase_counts, file.path(dir_post, "phrase_counts.csv"))

p_phr <- phrase_counts |>
  group_by(phrase) |> filter(sum(n) > 0) |> ungroup() |>
  mutate(period = factor(period, c("before", "after"), c("Before", "After")),
         phrase = str_replace_all(phrase, "_", " ")) |>
  ggplot(aes(n, fct_reorder(phrase, n, sum), fill = period)) +
  geom_col(position = "dodge") +
  facet_wrap(~channel) +
  scale_fill_manual(values = c(Before = "#2b8cbe", After = "#e34a33")) +
  labs(title = "Phrases by channel and period",
       subtitle = "Period = comment date before/after 3 Nov 2026",
       x = "Occurrences", y = NULL, fill = "Comment posted") +
  theme_minimal()
save_plot(p_phr, "p3_phrases", w = 9, h = 5)

## iv. Keyness: each channel vs. the other two; after vs. before
dfm_chan <- dfm_group(dfm_yt, groups = channel_title)
key_plot <- function(target, name) {
  ks <- textstat_keyness(dfm_chan, target = target)
  write_csv(head(ks, 25) |> bind_rows(tail(ks, 25)),
            file.path(dir_post, paste0("keyness_", name, ".csv")))
  p <- textplot_keyness(ks, n = 15, color = c("#e34a33", "grey60")) +
    labs(title = paste0("Keyness: comments on ", target, " videos vs. the other two channels"),
         subtitle = "Chi-squared; grey = the other two channels") +
    theme(legend.position = "bottom")
  save_plot(p, paste0("p4_keyness_", name), w = 9, h = 7)
  ks
}
ks_nbc <- key_plot("NBC News", "nbc")
ks_fox <- key_plot("Fox News", "fox")
ks_bbc <- key_plot("BBC News", "bbc")

dfm_per <- dfm_group(dfm_yt, groups = period)
ks_per <- textstat_keyness(dfm_per, target = "after")
write_csv(head(ks_per, 25) |> bind_rows(tail(ks_per, 25)),
          file.path(dir_post, "keyness_period.csv"))
p_kper <- textplot_keyness(ks_per, n = 15, color = c("#e34a33", "#2b8cbe")) +
  labs(title = "Keyness: comments after Election Day vs. before",
       subtitle = "Chi-squared; red = after 3 Nov, blue = before") +
  theme(legend.position = "bottom")
save_plot(p_kper, "p4_keyness_period", w = 9, h = 7)

## v. Sentiment (LSD2015, dfm_lookup)
dfm_sent <- dfm(toks_all) |> dfm_lookup(data_dictionary_LSD2015)
sent <- convert(dfm_sent, to = "data.frame") |>
  as_tibble() |>
  bind_cols(docvars(dfm_sent) |> select(channel_title, period)) |>
  mutate(pos = positive + neg_negative, neg = negative + neg_positive,
         dict_label = case_when(pos > neg ~ "positive", neg > pos ~ "negative",
                                TRUE ~ "neither"))
sent_summary <- sent |>
  group_by(channel = channel_title, period) |>
  summarise(comments = n(),
            share_positive = mean(dict_label == "positive"),
            share_negative = mean(dict_label == "negative"),
            share_neither  = mean(dict_label == "neither"), .groups = "drop") |>
  mutate(across(where(is.double), \(x) round(x, 3)))
write_csv(sent_summary, file.path(dir_post, "sentiment_by_channel_period.csv"))

p_sent <- sent_summary |>
  pivot_longer(c(share_positive, share_negative), names_to = "label", values_to = "share") |>
  mutate(label = recode(label, share_positive = "Positive", share_negative = "Negative"),
         period = factor(period, c("before", "after"), c("Before", "After"))) |>
  ggplot(aes(period, share, fill = label)) +
  geom_col(position = "dodge") +
  facet_wrap(~channel) +
  scale_y_continuous(labels = scales::percent) +
  scale_fill_manual(values = c(Positive = "#2b8cbe", Negative = "#e34a33")) +
  labs(title = "Dictionary sentiment by channel and period",
       subtitle = "LSD2015; label = whichever of positive/negative words is more frequent",
       x = "Comment date relative to Election Day", y = "Share of comments", fill = NULL) +
  theme_minimal()
save_plot(p_sent, "p5_sentiment", w = 9, h = 5)

## Validation: 40 random comments, coded by hand (file stays local)
val_file <- file.path(dir_raw, "sentiment_validation_coded.csv")
if (!file.exists(val_file)) {
  set.seed(2026)
  sent |> slice_sample(n = 40) |>
    transmute(doc_id, channel = channel_title, dict_label,
              text = as.character(corp_yt)[doc_id], hand_label = NA_character_) |>
    write_csv(val_file)
}
val <- read_csv(val_file, show_col_types = FALSE)
if (all(!is.na(val$hand_label))) {
  lv <- c("positive", "negative", "neither")
  tab <- table(dictionary = factor(val$dict_label, lv), hand = factor(val$hand_label, lv))
  po <- sum(diag(tab)) / sum(tab)
  pe <- sum(rowSums(tab) * colSums(tab)) / sum(tab)^2
  val_summary <- tibble(n = sum(tab), agreement = round(po, 3),
                        cohens_kappa = round((po - pe) / (1 - pe), 3))
  write_csv(as_tibble(tab), file.path(dir_post, "sentiment_validation_confusion.csv"))
  write_csv(val_summary, file.path(dir_post, "sentiment_validation_agreement.csv"))
}

## How LSD2015 scores common election words
election_words <- c("landslide", "rigged", "fraud", "win", "wins", "won", "lose", "lost",
                    "beat", "crushed", "destroyed", "victory", "defeat", "sweep", "flip",
                    "free", "great", "trust", "wave", "blue", "red", "left", "right", "liberal")
lsd_check <- tibble(word = election_words) |>
  mutate(lsd = map_chr(word, \(w) {
    hit <- dfm(tokens(w)) |> dfm_lookup(data_dictionary_LSD2015) |> convert("data.frame")
    cats <- names(hit)[-1][unlist(hit[1, -1]) > 0]
    if (length(cats)) paste(cats, collapse = "+") else "-"
  }),
  hits = map_int(word, \(w) sum(dfm_select(dfm(toks_all), pattern = w, valuetype = "fixed"))))
write_csv(lsd_check, file.path(dir_post, "lsd_election_words.csv"))


## ---- Optional: same request with httr2 ------------------------------------
## tuber uses YouTube's default order ("time"); compare with "relevance".
one_vid <- per_video |> slice_max(n_reported, n = 1) |> pull(video_id)
first_page <- function(ord) cached(paste0("httr2_first_page_", ord), {
  request("https://www.googleapis.com/youtube/v3/commentThreads") |>
    req_url_query(part = "snippet", videoId = one_vid, maxResults = 100,
                  order = ord, textFormat = "plainText") |>
    req_headers_redacted("x-goog-api-key" = Sys.getenv("YOUTUBE_KEY")) |>
    req_perform() |> resp_body_json()
})
tuber_ids <- comments |> filter(video_id == one_vid, !is_reply) |> pull(comment_id)
httr2_check <- map(c("time", "relevance"), \(ord) {
  ids <- map_chr(first_page(ord)$items, "id")
  tibble(video_id = one_vid, order = ord, first_page = length(ids),
         in_tuber_first100 = sum(ids %in% head(tuber_ids, 100)),
         in_tuber_collection = sum(ids %in% tuber_ids))
}) |> list_rbind()
write_csv(httr2_check, file.path(dir_post, "httr2_check.csv"))


## ---- Quota used this run (appended to the log) ----------------------------
quota_now <- as_tibble(yt_get_quota_usage()) |>
  filter(bucket %in% c("data", "search")) |>
  transmute(run_at = format(Sys.time(), tz = "UTC", usetz = TRUE),
            bucket, quota_used, quota_limit, note = "logged")
if (sum(quota_now$quota_used) > 0)
  write_csv(quota_now, file.path(dir_post, "quota_used.csv"),
            append = file.exists(file.path(dir_post, "quota_used.csv")))
