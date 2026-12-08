library(tuber)
library(tidyverse)
library(quanteda)
library(quanteda.textstats)
library(quanteda.textplots)

# Pulling results from August 2019
searchAug2019 <- yt_search(term  = "Teacher Shortage",
                        published_after  = "2019-08-01T00:00:00Z",
                        published_before = "2019-08-31T00:00:00Z",
                        order            = "relevance",
                        region_code = "US",
                        relevance_language = "en",
                        max_results      = 500,
                        get_all = TRUE) 

#filtering those results for relevancy to education
refined_searchAug2019 <- searchAug2019 |>
  filter(str_detect(
    paste(title, description),
    regex("teacher|education|educator|classroom|student", ignore_case = TRUE)
  ))



vids <- search2019to2020 |> distinct(video_id) |> pull(video_id)

stats <- get_video_stats(vids, include_content_details = TRUE)  # 50 ids per unit
video_info <- search2019to2020 |>
  select(video_id, title, channel_id, channel_title, published_at) |>
  left_join(stats, by = "video_id") |>
  arrange(desc(comment_count)) |>
  select(channel_title, title, view_count, comment_count, video_id)

## 5c. Many videos, politely, with a log. Comments may be disabled, the video
## may be gone, or the quota may run out — record each outcome, do not stop.
dir_yt <- "data/youtube_teachershortage"
dir.create(dir_yt, recursive = TRUE, showWarnings = FALSE)

## Disabled comments and empty sections arrive as WARNINGS (classes
## tuber_comments_disabled, tuber_no_comments) with an empty data frame;
## other failures are errors. Record which.
collect_comments <- function(video_id, n_max = 300) {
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
  Sys.sleep(.1)                                   # be polite-ish
  if (inherits(out, "error")) {
    return(list(data = NULL,
                log  = tibble(video_id, status = "error", n = 0L,
                              message = conditionMessage(out))))
  }
  list(data = as_tibble(out),
       log  = tibble(video_id, status, n = nrow(out), message = NA_character_))
}

targets <- video_info |>
  filter(comment_count > 0) |>
  slice_max(view_count, n = 10) |>
  pull(video_id)

runs <- map(targets, collect_comments, .progress = TRUE)

yt_log <- map(runs, "log") |> list_rbind() |>
  mutate(collected_at = format(Sys.time(), tz = "UTC", usetz = TRUE))
yt_comments <- map(runs, "data") |> list_rbind() |>
  left_join(video_info |> select(video_id, channel_title, video_title = title),
            by = "video_id")

write_csv(yt_log, file.path(dir_yt, "collection_log.csv"))
write_rds(yt_comments, file.path(dir_yt, "comments.rds"))   # data/ is gitignored

## 5d. Manifest: how this was collected — the query, not the key
manifest <- list(
  source       = "YouTube Data API v3 via tuber",
  tuber        = as.character(packageVersion("tuber")),
  credential   = "API key (public data only)",
  collected_at = format(Sys.time(), tz = "UTC", usetz = TRUE),
  search       = list(term = "US midterm elections", order = "relevance",
                      published_after  = "2026-09-01T00:00:00Z",
                      published_before = "2026-10-28T00:00:00Z",
                      returned = nrow(mtelection),
                      total_reported = attr(mtelection, "total_results")),
  selection    = "10 most-viewed results with comments enabled; max 300 comments each",
  n_videos     = length(targets),
  n_comments   = nrow(yt_comments),
  retention    = "Delete or refresh within 30 days (YouTube API Developer Policies III.E.4)",
  delete_by    = format(Sys.Date() + 30)
)
jsonlite::write_json(manifest, file.path(dir_yt, "manifest.json"),
                     auto_unbox = TRUE, pretty = TRUE)

