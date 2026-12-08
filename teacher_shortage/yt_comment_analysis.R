library(quanteda)
library(quanteda.textmodels)
library(quanteda.textplots)
library(quanteda.textstats)
library(readr)
library(ggplot2)
library(jsonlite)
library(lubridate)
library(dplyr)
library(knitr)


## Video Data

# Creates a data frame of view and video count information by month
videos_raw <- fromJSON("data/texas-teacher-shortage-youtube-comments/data/videos.json")
videos_by_month <- videos_raw |>
  group_by(month = floor_date(as.Date(videos_raw$published_at), "month")) |>
  summarize(
    avg_views = mean(view_count, na.rm = TRUE),
    median_views = median(view_count, na.rm = TRUE),
    total_views = sum(view_count, na.rm = TRUE),
    video_count = n(),
    .groups = "drop"
  )

# Plot of Number of Videos by Month
ggplot(videos_by_month, aes(x = month, y = video_count)) +
  geom_line(color = "darkred") +
  geom_point(color = "darkred") +
  labs(
    title = "Number of Videos Published Each Month",
    x = "Month",
    y = "Number of Videos"
  ) +
  scale_x_date(date_breaks = "4 months", date_labels = "%b %Y") +
  theme_minimal() +
  theme(
    axis.text.x = element_text(angle = 45, hjust = 1),
    text = element_text(family = "serif"),
    panel.grid.major.x = element_blank(),
    panel.grid.minor.x = element_blank()
  )

# Plot of Median Number of Views by Month
ggplot(videos_by_month, aes(x = month, y = median_views)) +
  geom_line(color = "coral") +
  geom_point(color = "coral") +
  labs(
    title = "Meadian Number of Views Each Month",
    x = "Month",
    y = "Median Number of Views"
  ) +
  scale_x_date(date_breaks = "4 months", date_labels = "%b %Y") +
  scale_y_continuous(
    labels = scales::label_comma(),
    breaks = scales::breaks_pretty(n = 6)
  ) +
  theme_minimal() +
  theme(
    axis.text.x = element_text(angle = 45, hjust = 1),
    text = element_text(family = "serif"),
    panel.grid.major.x = element_blank(),
    panel.grid.minor.x = element_blank()
  )

# Plot of Total Number of Views by Month
ggplot(videos_by_month, aes(x = month, y = total_views)) +
  geom_line(color = "gold") +
  geom_point(color = "gold") +
  labs(
    title = "Total Number of Views Each Month",
    x = "Month",
    y = "Number of Views"
  ) +
  scale_x_date(date_breaks = "4 months", date_labels = "%b %Y") +
  scale_y_continuous(
    labels = scales::label_comma(),
    breaks = scales::breaks_pretty(n = 6)
  ) +
  theme_minimal() +
  theme(
    axis.text.x = element_text(angle = 45, hjust = 1),
    text = element_text(family = "serif"),
    panel.grid.major.x = element_blank(),
    panel.grid.minor.x = element_blank()
  )

# Summary table of Video Data
# Creates the 4 month aggregated data frame
four_month_summary <- videos_by_month |>
  mutate(
    period_month = ((month(month) - 8) %% 12) %/% 4 * 4 + 8,
    period_month = ((period_month - 1) %% 12) + 1,
    period_year = year(month) -
      ifelse(month(month) < 4, 1, 0),
    period_start = make_date(period_year, period_month, 1)
  ) |>
  group_by(period_start) |>
  summarize(
    video_count = sum(video_count, na.rm = TRUE),
    avg_views = sum(total_views, na.rm = TRUE) /
      sum(video_count, na.rm = TRUE),
    median_views = median(total_views, na.rm = TRUE),
    total_views = sum(total_views, na.rm = TRUE),
    .groups = "drop"
  )
# Formats data for display in table
four_month_summary <- four_month_summary |>
  mutate(
    period = paste(
      format(period_start, "%b"),
      "-",
      format(period_start %m+% months(3), "%b %Y")
    ),
    across(c(avg_views, median_views), round)
  ) |>
  select(period, avg_views, median_views, total_views, video_count)
knitr::kable(
  four_month_summary,
  col.names = c(
    "Period",
    "Average Views",
    "Median Views",
    "Total Views",
    "Number of Videos"
  ),
  caption = "YouTube Video Metrics by Four-Month Period"
)

## Video Title Data

# Creates a corpus of video titles
videos_corpus <- corpus(videos_raw, text_field = "title")
video_tokens <-tokens(
  videos_corpus,
  remove_punct = TRUE,
  remove_numbers = TRUE
) |>
  tokens_tolower() |>
  tokens_remove(stopwords("en"))
video_dfm <- dfm(video_tokens)


# # Create bigram DFM and analyzes for most frequent bigrams
# video_bigrams <- tokens_ngrams(
#   video_tokens,
#   n = 2
# )
# video_bigram_dfm <- dfm(video_bigrams)
# video_bigram_freq <- textstat_frequency(
#   video_bigram_dfm,
#   n = 30
# )

# Comparing Word Frequency in the top and bottom decile of videos by number of comments
# Calculate decile cutoffs
deciles <- quantile(
  videos_raw$comment_count_reported,
  probs = c(0.10, 0.90),
  na.rm = TRUE
)
# Classify videos and create a corpus and DFM with only top and bottom deciles
videos_decile <- videos_raw |>
  mutate(
    comment_group = case_when(
      comment_count_reported <= deciles[1] ~ "Bottom",
      comment_count_reported >= deciles[2] ~ "Top",
      TRUE ~ NA_character_
    )
  ) |>
  filter(!is.na(comment_group))
decile_corpus <- corpus(
  videos_decile,
  text_field = "title"
)
decile_tokens <- tokens(
  decile_corpus,
  remove_punct = TRUE,
  remove_numbers = TRUE
) |>
  tokens_tolower() |>
  tokens_remove(stopwords("en")) |>
  tokens_remove(
    pattern = "|",
    valuetype = "fixed",
    case_insensitive = FALSE
  )
decile_dfm <- dfm(decile_tokens)
decile_grouped_dfm <- dfm_group(
  decile_dfm,
  groups = docvars(decile_dfm, "comment_group")
)

# # Get relative frequencies and compare keyness between top and bottom decile of videos by number of comments
# title_word_freq <- textstat_frequency(
#   decile_grouped_dfm,
#   groups = docnames(decile_grouped_dfm)
# )
# title_keyness <- textstat_keyness(
#   decile_dfm,
#   target = docvars(decile_dfm, "comment_group") == "Top"
# ) |>
#   mutate(
#     p_adjusted = p.adjust(p, method = "BH")
#   ) |>
#   arrange(p_adjusted)
# head(title_keyness, 30)
# significant_keyness <- filter(
#   title_keyness,
#   title_keyness$p_adjusted <= 0.05
# )

## Comment Data

# Creates a Corpus of Comments
comments_raw <- stream_in(file("data/texas-teacher-shortage-youtube-comments/data/comments.jsonl"))
comments_corpus <- corpus(comments_raw)
comments_tokens <-tokens(
  comments_corpus,
  remove_punct = TRUE,
  remove_numbers = TRUE
  ) |>
  tokens_tolower() |>
  tokens_remove(stopwords("en"))
comments_dfm <- dfm(video_tokens)
topfeatures(comments_dfm, 30)

# # Creates bigram DFM and analyzes for most frequent bigrams
# comments_bigram <- tokens_ngrams(
#   comments_tokens,
#   n = 2
# )
# comments_bigram_dfm <- dfm(comments_bigram)
# comments_bigram_freq <- textstat_frequency(
#   comments_bigram_dfm,
#   n = 30
# )


