## =============================================================================
## EPPS 6302 — Assignment 8: Record Linkage (TRS x TEA, simulated)
##
## Builds on record_linkage_workshop.R (Karl Ho). The data generator,
## standardization and deterministic rules are the workshop's code, unchanged,
## so the simulation reproduces with set.seed(42). What this script adds:
##   2a  corruption rate 0.10 / 0.20 / 0.40
##   2b  sensitivity_analysis() against the full answer key
##   2c  blocking on first letter of standardized last name
##   2d  data-driven field weights, log(m/u)
##   3   threshold curve 0.70-0.99, chosen threshold, review band
##   4   error diagnosis, downstream bias, deterministic-only comparison, EM
##
## Where things go
##   data/linkage/        simulated records and pair-level files -> GITIGNORED
##   files/assign08/      aggregate tables (record IDs + similarities only,
##                        no names or dates)                    -> posted
##   files/assign08_figs/ threshold curve                       -> posted
## =============================================================================

required_packages <- c("tidyverse", "stringdist", "phonics", "data.table", "logger")
invisible(lapply(required_packages, library, character.only = TRUE))
log_threshold(WARN)                  # keep the workshop's log_info() calls quiet
print(packageVersion("stringdist"))

dir_data <- "data/linkage"           # gitignored
dir_post <- "files/assign08"
fig_dir  <- "files/assign08_figs"
for (d in c(dir_data, dir_post, fig_dir)) dir.create(d, recursive = TRUE, showWarnings = FALSE)

# Decision rules carried through the whole script ---------------------------
WORKSHOP_W  <- c(last = 0.40, first = 0.30, dob = 0.30)
WORKSHOP_T  <- 0.95                   # workshop LINK rule: score > 0.95
THRESHOLDS  <- round(seq(0.70, 0.99, by = 0.01), 2)

# =============================================================================
# 0. Workshop code: generator, standardization, deterministic rules
#    (copied from record_linkage_workshop.R without changes)
# =============================================================================

create_trs_data <- function(n = 500) {
  first_names <- c("John", "Maria", "Robert", "Jennifer", "Michael", "Sarah",
                   "David", "Patricia", "James", "Linda", "Daniel", "Barbara")
  last_names <- c("Smith", "Johnson", "Williams", "Brown", "Jones", "Garcia",
                  "Miller", "Davis", "Rodriguez", "Martinez", "Hernandez", "Lopez")
  trs <- tibble(
    record_id = paste0("TRS_", 1:n),
    first_name = sample(first_names, n, replace = TRUE),
    last_name = sample(last_names, n, replace = TRUE),
    dob = sample(seq(as.Date("1950-01-01"), as.Date("1985-12-31"), by = "day"), n),
    years_service = sample(5:40, n, replace = TRUE),
    salary_group = sample(c("Elementary", "Secondary", "Administration"), n, replace = TRUE),
    retirement_date = NA_Date_
  ) %>%
    mutate(
      retirement_date = case_when(
        years_service > 30 ~ as.Date(paste0(2020 + sample(0:4, n, replace = TRUE),
                                            "-",
                                            sample(1:12, n, replace = TRUE, prob = rep(1/12, 12)),
                                            "-01")),
        TRUE ~ NA_Date_
      )
    )
  trs
}

create_tea_data <- function(trs, n = 500, num_matches = 100, corruption_rate = 0.2) {
  first_names <- c("John", "Maria", "Robert", "Jennifer", "Michael", "Sarah",
                   "David", "Patricia", "James", "Linda", "Daniel", "Barbara",
                   "Jon", "Mary", "Rob", "Jen", "Mike", "Sara")
  last_names <- c("Smith", "Smithe", "Smyth", "Johnson", "Jonson", "Williams",
                  "Brown", "Jones", "Garcia", "Miller", "Davis", "Rodriguez",
                  "Martinez", "Hernandez", "Lopez", "Sanchez")
  tea <- tibble(
    record_id = paste0("TEA_", 1:n),
    first_name = sample(first_names, n, replace = TRUE),
    last_name = sample(last_names, n, replace = TRUE),
    dob = sample(seq(as.Date("1950-01-01"), as.Date("1985-12-31"), by = "day"), n),
    certification = sample(c("Science", "Math", "English", "Social Studies", "Special Ed"), n, replace = TRUE),
    school_district = sample(paste0("District_", 1:50), n, replace = TRUE),
    hire_date = sample(seq(as.Date("1990-01-01"), as.Date("2020-12-31"), by = "day"), n)
  )
  tea$first_name[1:num_matches] <- trs$first_name[1:num_matches]
  tea$last_name[1:num_matches] <- trs$last_name[1:num_matches]
  tea$dob[1:num_matches] <- trs$dob[1:num_matches]
  corruption_indices <- sample(1:num_matches, size = round(num_matches * corruption_rate), replace = FALSE)
  for (idx in corruption_indices) {
    flip <- sample(1:3, 1)
    if (flip == 1) {
      tea$first_name[idx] <- abbreviate(tea$first_name[idx], minlength = 3)
    } else if (flip == 2) {
      last_chars <- nchar(tea$last_name[idx])
      if (last_chars > 1) {
        typo_pos <- sample(1:last_chars, 1)
        wrong_char <- sample(letters[!(letters %in% unlist(strsplit(tea$last_name[idx], "")))], 1)
        tea$last_name[idx] <- paste0(
          substr(tea$last_name[idx], 1, typo_pos - 1),
          wrong_char,
          substr(tea$last_name[idx], typo_pos + 1, last_chars)
        )
      }
    } else {
      tea$dob[idx] <- tea$dob[idx] + sample(c(-1, 1), 1)
    }
  }
  tea
}

create_validation_set <- function(trs, tea, num_matches = 100) {
  tibble(
    trs_record_id = trs$record_id[1:num_matches],
    tea_record_id = tea$record_id[1:num_matches],
    is_match = TRUE
  )
}

standardize_names <- function(name) {
  name %>% tolower() %>% str_trim() %>% str_squish() %>% str_replace_all("[^a-z ]", "")
}

standardize <- function(df) {
  df %>% mutate(
    first_name_std = standardize_names(first_name),
    last_name_std  = standardize_names(last_name),
    first_initial  = substr(first_name_std, 1, 1),
    dob_std        = as.Date(dob)
  )
}

# Workshop deterministic_linkage(), unchanged in logic
deterministic_linkage <- function(data_a, data_b) {
  matches <- tibble(); remaining_a <- data_a; remaining_b <- data_b

  rule1 <- remaining_a %>%
    inner_join(remaining_b, by = c("last_name_std", "first_name_std", "dob_std"),
               suffix = c("_a", "_b")) %>%
    mutate(rule_applied = "Rule_1_FullName_DOB", confidence = 0.99) %>%
    select(record_id_a, record_id_b, rule_applied, confidence)
  matches <- bind_rows(matches, rule1)
  remaining_a <- anti_join(remaining_a, rule1, by = c(record_id = "record_id_a"))
  remaining_b <- anti_join(remaining_b, rule1, by = c(record_id = "record_id_b"))

  rule2 <- remaining_a %>%
    inner_join(remaining_b, by = c("last_name_std", "first_initial", "dob_std"),
               suffix = c("_a", "_b")) %>%
    mutate(rule_applied = "Rule_2_LastName_Initial_DOB", confidence = 0.95) %>%
    select(record_id_a, record_id_b, rule_applied, confidence)
  matches <- bind_rows(matches, rule2)
  remaining_a <- anti_join(remaining_a, rule2, by = c(record_id = "record_id_a"))
  remaining_b <- anti_join(remaining_b, rule2, by = c(record_id = "record_id_b"))

  rule3 <- remaining_a %>%
    cross_join(remaining_b, suffix = c("_a", "_b")) %>%
    filter(last_name_std_a == last_name_std_b,
           first_name_std_a == first_name_std_b,
           abs(as.numeric(dob_std_a - dob_std_b)) <= 1) %>%
    select(record_id_a, record_id_b) %>%
    mutate(rule_applied = "Rule_3_DOBFlex", confidence = 0.90)
  if (nrow(rule3) > 0) {
    rule3 <- rule3 %>% distinct(record_id_a, .keep_all = TRUE)
    matches <- bind_rows(matches, rule3)
    remaining_a <- anti_join(remaining_a, rule3, by = c(record_id = "record_id_a"))
    remaining_b <- anti_join(remaining_b, rule3, by = c(record_id = "record_id_b"))
  }

  list(matches = matches, remaining_a = remaining_a, remaining_b = remaining_b,
       summary = c(rule1 = nrow(rule1), rule2 = nrow(rule2), rule3 = nrow(rule3)))
}

# =============================================================================
# 1. Helpers added for this assignment
# =============================================================================

# Regenerate the whole simulation at a given corruption rate. The seed is reset
# first, so TRS and the uncorrupted part of TEA are identical across rates.
simulate <- function(corruption_rate = 0.2) {
  set.seed(42)
  trs <- create_trs_data(500)
  tea <- create_tea_data(trs, 500, num_matches = 100, corruption_rate = corruption_rate)
  list(trs = standardize(trs), tea = standardize(tea),
       key = create_validation_set(trs, tea), rate = corruption_rate)
}

# All pairs of two record sets with the workshop's three similarities.
# Same similarity definitions as the workshop (Jaro-Winkler; DOB 1 / 0.95 / 0),
# vectorized instead of the sapply() loop. `block = TRUE` keeps only pairs whose
# standardized last names share their first letter (2c).
score_pairs <- function(a, b, block = FALSE) {
  ln <- 1 - stringdistmatrix(a$last_name_std,  b$last_name_std,  method = "jw")
  fn <- 1 - stringdistmatrix(a$first_name_std, b$first_name_std, method = "jw")
  dd <- abs(outer(as.numeric(a$dob_std), as.numeric(b$dob_std), "-"))
  db <- ifelse(dd == 0, 1, ifelse(dd == 1, 0.95, 0))
  pairs <- tibble(
    record_id_a    = rep(a$record_id, times = nrow(b)),
    record_id_b    = rep(b$record_id, each  = nrow(a)),
    last_name_sim  = as.vector(ln),
    first_name_sim = as.vector(fn),
    dob_sim        = as.vector(db),
    same_block     = as.vector(outer(substr(a$last_name_std, 1, 1),
                                     substr(b$last_name_std, 1, 1), "=="))
  )
  if (block) pairs <- filter(pairs, same_block)
  pairs
}

# Weighted score on a 0-1 scale: weights are normalized to sum to 1, so the
# workshop's thresholds keep their meaning when the weights change.
add_score <- function(pairs, w) {
  w <- w / sum(w)
  pairs %>% mutate(match_score = w[["last"]]  * last_name_sim +
                                 w[["first"]] * first_name_sim +
                                 w[["dob"]]   * dob_sim)
}

# Precision / recall / F1 of a set of links against the FULL answer key
evaluate <- function(links, key) {
  links <- distinct(links, record_id_a, record_id_b)
  truth <- key %>% transmute(record_id_a = trs_record_id, record_id_b = tea_record_id)
  tp <- nrow(semi_join(links, truth, by = c("record_id_a", "record_id_b")))
  fp <- nrow(links) - tp
  fn <- nrow(truth) - tp
  p  <- if (tp + fp > 0) tp / (tp + fp) else NA_real_
  r  <- tp / (tp + fn)
  tibble(links = nrow(links), tp = tp, fp = fp, fn = fn,
         precision = p, recall = r,
         f1 = if (is.na(p) || p + r == 0) NA_real_ else 2 * p * r / (p + r))
}

is_true <- function(pairs, key) {
  paste(pairs$record_id_a, pairs$record_id_b) %in%
    paste(key$trs_record_id, key$tea_record_id)
}

# Full pipeline: deterministic rules, then probabilistic step on what remains.
# The workshop rule is LINK if score > threshold (strict); the curve uses >=.
run_linkage <- function(sim, w = WORKSHOP_W, threshold = WORKSHOP_T,
                        block = FALSE, strict = TRUE) {
  det   <- deterministic_linkage(sim$trs, sim$tea)
  pairs <- score_pairs(det$remaining_a, det$remaining_b, block = block) %>% add_score(w)
  prob  <- if (strict) filter(pairs, match_score >  threshold)
           else        filter(pairs, match_score >= threshold)
  combined <- bind_rows(select(det$matches, record_id_a, record_id_b),
                        select(prob,        record_id_a, record_id_b))
  list(det = det, pairs = pairs, prob = prob, combined = combined)
}

# =============================================================================
# 2a. Corruption rate 0.10 / 0.20 / 0.40 (workshop weights, threshold, no blocking)
# =============================================================================

sims <- map(c(`0.10` = 0.10, `0.20` = 0.20, `0.40` = 0.40), simulate)

# Raw simulated records stay in data/ (gitignored); never posted
iwalk(sims, \(s, r) {
  write_csv(s$trs, file.path(dir_data, paste0("trs_rate", r, ".csv")))
  write_csv(s$tea, file.path(dir_data, paste0("tea_rate", r, ".csv")))
})

tab_2a <- imap_dfr(sims, \(s, r) {
  res <- run_linkage(s)
  tibble(corruption_rate = as.numeric(r),
         rule1 = res$det$summary[["rule1"]],
         rule2 = res$det$summary[["rule2"]],
         rule3 = res$det$summary[["rule3"]],
         probabilistic = nrow(res$prob),
         prob_pairs_compared = nrow(res$pairs)) %>%
    bind_cols(evaluate(res$combined, s$key))
})
print(tab_2a)
write_csv(tab_2a, file.path(dir_post, "t2a_corruption_rates.csv"))

# =============================================================================
# 2b. Fix the answer key in sensitivity_analysis()
# =============================================================================

sim <- sims[["0.20"]]                       # workshop default from here on
base <- run_linkage(sim)                    # workshop weights, no blocking

# The workshop version: probabilistic pairs only, key sliced to first 100 rows,
# thresholds 0.70-0.95 by 0.05. `key_rows = Inf` removes the slice.
sensitivity_workshop <- function(all_comparisons, key, key_rows = 100,
                                 thresholds = round(seq(0.70, 0.99, by = 0.05), 2)) {
  map_dfr(thresholds, \(t) {
    test <- all_comparisons %>% filter(match_score >= t)
    k <- key %>% slice(seq_len(min(key_rows, nrow(key))))
    evaluate(test, k) %>% mutate(threshold = t, .before = 1)
  })
}

# Full evaluation: what the linked file actually contains at threshold t,
# deterministic links + probabilistic links, against every row of the key.
threshold_curve <- function(res, key, thresholds = THRESHOLDS) {
  map_dfr(thresholds, \(t) {
    links <- bind_rows(select(res$det$matches, record_id_a, record_id_b),
                       res$pairs %>% filter(match_score >= t) %>%
                         select(record_id_a, record_id_b))
    evaluate(links, key) %>% mutate(threshold = t, .before = 1)
  })
}

cat("Validation rows:", nrow(sim$key), "\n")
sens_sliced <- sensitivity_workshop(base$pairs, sim$key, key_rows = 100)
sens_full   <- sensitivity_workshop(base$pairs, sim$key, key_rows = Inf)
curve_base  <- threshold_curve(base, sim$key)

tab_2b <- sens_sliced %>%
  select(threshold, precision_sliced = precision, recall_sliced = recall, f1_sliced = f1) %>%
  left_join(sens_full %>% select(threshold, precision_fullkey = precision,
                                 recall_fullkey = recall, f1_fullkey = f1),
            by = "threshold") %>%
  left_join(curve_base %>% select(threshold, precision_combined = precision,
                                  recall_combined = recall, f1_combined = f1),
            by = "threshold")
print(tab_2b)
cat("Max |change| from removing the slice:",
    max(abs(c(tab_2b$recall_fullkey - tab_2b$recall_sliced,
              tab_2b$precision_fullkey - tab_2b$precision_sliced)), na.rm = TRUE), "\n")
write_csv(tab_2b, file.path(dir_post, "t2b_answer_key_fix.csv"))

# What the slice would do if the key were not exactly 100 rows: a key built
# with more true matches (num_matches = 150) and the same 100-row shortcut.
set.seed(42)
trs150 <- create_trs_data(500)
tea150 <- create_tea_data(trs150, 500, num_matches = 150, corruption_rate = 0.2)
sim150 <- list(trs = standardize(trs150), tea = standardize(tea150),
               key = create_validation_set(trs150, tea150, num_matches = 150))
res150 <- run_linkage(sim150)
tab_2b_150 <- bind_rows(
  sensitivity_workshop(res150$pairs, sim150$key, 100) %>% mutate(key = "first 100 rows"),
  sensitivity_workshop(res150$pairs, sim150$key, Inf) %>% mutate(key = "all 150 rows")
) %>% select(key, threshold, links, tp, fp, fn, precision, recall, f1)
print(tab_2b_150)
write_csv(tab_2b_150, file.path(dir_post, "t2b_slice_with_150_matches.csv"))

# =============================================================================
# 2c. Blocking on first letter of standardized last name
# =============================================================================

tab_2c <- imap_dfr(sims, \(s, r) {
  nb <- run_linkage(s)                       # workshop weights, threshold > 0.95
  bl <- run_linkage(s, block = TRUE)
  left <- s$key %>%
    filter(trs_record_id %in% nb$det$remaining_a$record_id) %>%
    transmute(record_id_a = trs_record_id, record_id_b = tea_record_id)
  lost <- anti_join(left, bl$pairs, by = c("record_id_a", "record_id_b"))
  bind_rows(
    evaluate(nb$combined, s$key) %>% mutate(blocking = "none",
                                            candidate_pairs = nrow(nb$pairs),
                                            true_matches_unreachable = 0L),
    evaluate(bl$combined, s$key) %>% mutate(blocking = "last-name first letter",
                                            candidate_pairs = nrow(bl$pairs),
                                            true_matches_unreachable = nrow(lost))
  ) %>% mutate(corruption_rate = as.numeric(r),
               true_matches_left_for_prob = nrow(left))
}) %>%
  select(corruption_rate, blocking, candidate_pairs, true_matches_left_for_prob,
         true_matches_unreachable, links, tp, fp, fn, precision, recall, f1)
print(tab_2c)
write_csv(tab_2c, file.path(dir_post, "t2c_blocking.csv"))

# Which corruptions does blocking remove, across all three rates?
first_letter_typos <- imap_dfr(sims, \(s, r) {
  k <- 1:100
  tibble(corruption_rate = as.numeric(r),
         last_name_typos = sum(s$trs$last_name_std[k] != s$tea$last_name_std[k]),
         typo_in_first_letter = sum(substr(s$trs$last_name_std[k], 1, 1) !=
                                    substr(s$tea$last_name_std[k], 1, 1)))
})
print(first_letter_typos)
write_csv(first_letter_typos, file.path(dir_post, "t2c_first_letter_typos.csv"))

# =============================================================================
# 2d. Data-driven weights: log(m/u)
# =============================================================================
# Agreement = exact agreement on the standardized field (DOB: same day).
# m = share of true matches that agree, u = share of non-matches that agree,
# estimated on all 500 x 500 pairs using the answer key. This uses the key;
# 4d re-estimates m and u without it (EM).

all_pairs <- score_pairs(sim$trs, sim$tea) %>%
  mutate(truth = is_true(., sim$key))
write_rds(all_pairs, file.path(dir_data, "all_pairs_rate0.20.rds"))

agree <- function(p) tibble(last = p$last_name_sim == 1,
                            first = p$first_name_sim == 1,
                            dob = p$dob_sim == 1)
g <- agree(all_pairs)
mu <- tibble(
  field = c("last", "first", "dob"),
  m = map_dbl(g, \(x) mean(x[all_pairs$truth])),
  u = map_dbl(g, \(x) mean(x[!all_pairs$truth]))
) %>%
  mutate(log_m_over_u = log(m / u),
         weight_normalized = log_m_over_u / sum(log_m_over_u),
         workshop_weight = WORKSHOP_W[field])
print(mu)
write_csv(mu, file.path(dir_post, "t2d_m_u_weights.csv"))

MU_W <- setNames(mu$log_m_over_u, mu$field)

tab_2d <- bind_rows(
  evaluate(run_linkage(sim, WORKSHOP_W, block = TRUE)$combined, sim$key) %>%
    mutate(weights = "workshop 0.40/0.30/0.30"),
  evaluate(run_linkage(sim, MU_W, block = TRUE)$combined, sim$key) %>%
    mutate(weights = "log(m/u)")
) %>% mutate(threshold = "> 0.95", blocking = "yes") %>%
  select(weights, threshold, blocking, everything())
print(tab_2d)
write_csv(tab_2d, file.path(dir_post, "t2d_weights_performance.csv"))

# Same comparison at the other corruption rates, for the report
tab_2d_rates <- imap_dfr(sims, \(s, r) bind_rows(
  evaluate(run_linkage(s, WORKSHOP_W, block = TRUE)$combined, s$key) %>% mutate(weights = "workshop"),
  evaluate(run_linkage(s, MU_W,       block = TRUE)$combined, s$key) %>% mutate(weights = "log(m/u)")
) %>% mutate(corruption_rate = as.numeric(r), .before = 1))
print(tab_2d_rates)
write_csv(tab_2d_rates, file.path(dir_post, "t2d_weights_by_rate.csv"))

# =============================================================================
# 3. Calibrate: threshold curve for the final pipeline
#    (rate 0.20, blocking, log(m/u) weights, full answer key)
# =============================================================================

final <- run_linkage(sim, MU_W, block = TRUE, strict = FALSE)
curve_final <- threshold_curve(final, sim$key)
print(curve_final, n = Inf)
write_csv(curve_final, file.path(dir_post, "t3a_threshold_curve.csv"))

# Choice rule (3b): precision first. Precision = 1 from 0.89 up; recall = 1
# up to 0.97. The lowest error-free threshold (0.89) sits one step above the
# first false link (0.88), so it has no margin if the data are a little worse
# than the simulation. Take the middle of the error-free range instead.
safe <- curve_final %>% filter(precision == 1, recall == 1) %>% pull(threshold)
CHOSEN_T <- round(mean(range(safe)), 2)
cat("Error-free range:", range(safe), " chosen threshold:", CHOSEN_T, "\n")
# Robustness: the same curve at the other corruption rates
curve_rates <- imap_dfr(sims, \(s, r) threshold_curve(
  run_linkage(s, MU_W, block = TRUE, strict = FALSE), s$key) %>%
  mutate(corruption_rate = as.numeric(r), .before = 1))
write_csv(curve_rates, file.path(dir_post, "t3a_threshold_curve_by_rate.csv"))

p_curve <- curve_final %>%
  select(threshold, Precision = precision, Recall = recall, F1 = f1) %>%
  pivot_longer(-threshold, names_to = "metric") %>%
  ggplot(aes(threshold, value, colour = metric, linetype = metric)) +
  geom_vline(xintercept = CHOSEN_T, colour = "grey40", linetype = "dotted") +
  annotate("text", x = CHOSEN_T, y = min(curve_final$precision, curve_final$recall) - 0.01,
           label = paste0("chosen = ", CHOSEN_T), hjust = -0.05, size = 3.5,
           family = "serif") +
  geom_line(linewidth = 0.9) +
  geom_point(size = 1.4) +
  scale_colour_manual(values = c(F1 = "#1b9e77", Precision = "#d95f02", Recall = "#7570b3")) +
  scale_x_continuous(breaks = seq(0.70, 0.99, 0.05)) +
  labs(title = "Linkage quality by match-score threshold",
       subtitle = "Deterministic rules + probabilistic step (blocking, log(m/u) weights)\nCorruption rate 0.20; full answer key (100 true matches)",
       x = "Match-score threshold (link if score >= threshold)",
       y = NULL, colour = NULL, linetype = NULL) +
  theme_minimal(base_family = "serif") +
  theme(legend.position = "bottom", plot.title = element_text(face = "bold"),
        plot.title.position = "plot")
ggsave(file.path(fig_dir, "threshold_curve.png"), p_curve, width = 8, height = 5,
       dpi = 150, bg = "white")

# The workshop pipeline's curve too (no blocking, workshop weights), for comparison
write_csv(curve_base, file.path(dir_post, "t3a_threshold_curve_workshop.csv"))

# 3c. Review band: pairs scoring in [0.85, CHOSEN_T) that the rule does not link
review <- final$pairs %>%
  filter(match_score >= 0.85, match_score < CHOSEN_T) %>%
  mutate(truth = is_true(., sim$key))
review_ws <- base$pairs %>%                       # workshop band, workshop weights
  filter(match_score >= 0.85, match_score <= 0.95) %>%
  mutate(truth = is_true(., sim$key))
tab_3c <- tibble(
  pipeline = c("workshop (0.85-0.95, workshop weights)",
               paste0("final (0.85-", CHOSEN_T, ", log(m/u) weights)")),
  pairs_in_band = c(nrow(review_ws), nrow(review)),
  true_matches  = c(sum(review_ws$truth), sum(review$truth))
) %>% mutate(share_correct = true_matches / pairs_in_band)
print(tab_3c)
write_csv(tab_3c, file.path(dir_post, "t3c_review_band.csv"))
write_csv(review %>% select(-same_block), file.path(dir_post, "t3c_review_band_pairs.csv"))

# =============================================================================
# 4a. Diagnose errors at the chosen threshold
# =============================================================================
# At the chosen threshold the final pipeline makes almost no errors, so the
# lists below are the cases CLOSEST to being errors, flagged when they are one:
#   - FN list: the 10 lowest-scoring true matches that reached the
#     probabilistic step (pooled over corruption rates 0.10 / 0.20 / 0.40);
#     true matches removed by blocking are included with their unblocked score.
#   - FP list: the 10 highest-scoring non-matches among the candidate pairs
#     (pooled over rates): the next false links if the threshold were lowered.

wn <- MU_W / sum(MU_W)

# Cause: compare the two standardized records of a pair field by field
cause_of <- function(pairs, s = sim) {
  a <- s$trs[match(pairs$record_id_a, s$trs$record_id), ]
  b <- s$tea[match(pairs$record_id_b, s$tea$record_id), ]
  case_when(
    !pairs$truth ~ "unrelated people with similar names",
    a$first_name_std != b$first_name_std ~ "abbreviation (first name)",
    a$last_name_std  != b$last_name_std &
      substr(a$last_name_std, 1, 1) != substr(b$last_name_std, 1, 1) ~ "typo (last name, first letter: blocked)",
    a$last_name_std  != b$last_name_std ~ "typo (last name)",
    a$dob_std != b$dob_std ~ "date corruption (DOB +/- 1 day)",
    TRUE ~ "no corruption"
  )
}

# FN: the field losing the most weighted score (w * (1 - sim));
# FP: the field contributing the most weighted agreement (w * sim)
field_responsible <- function(ln, fn, db, type) {
  fields <- c("last name", "first name", "DOB")
  gain <- cbind(wn[["last"]] * ln, wn[["first"]] * fn, wn[["dob"]] * db)
  loss <- cbind(wn[["last"]] * (1 - ln), wn[["first"]] * (1 - fn), wn[["dob"]] * (1 - db))
  if_else(type == "false negative",
          fields[max.col(loss, ties.method = "first")],
          fields[max.col(gain, ties.method = "first")])
}

diag_pool <- imap_dfr(sims, \(s, r) {
  res      <- run_linkage(s, MU_W, threshold = CHOSEN_T, block = TRUE, strict = FALSE)
  unblock  <- score_pairs(res$det$remaining_a, res$det$remaining_b) %>% add_score(MU_W) %>%
    mutate(truth = is_true(., s$key))
  linked   <- paste(res$combined$record_id_a, res$combined$record_id_b)
  bind_rows(
    unblock %>% filter(truth) %>% mutate(type = "false negative"),
    unblock %>% filter(!truth, same_block) %>% slice_max(match_score, n = 10) %>%
      mutate(type = "false positive")
  ) %>%
    mutate(corruption_rate = as.numeric(r),
           linked = paste(record_id_a, record_id_b) %in% linked,
           is_error = if_else(type == "false negative", !linked, linked),
           cause = cause_of(., s))
})

# The unrelated records (TRS/TEA 101-500) are the same at every rate, so keep
# each pair once (its lowest-rate copy) before taking the top 10.
tab_4a_list <- diag_pool %>%
  arrange(corruption_rate) %>%
  distinct(type, record_id_a, record_id_b, match_score, .keep_all = TRUE) %>%
  group_by(type) %>%
  arrange(if_else(type == "false negative", match_score, -match_score), .by_group = TRUE) %>%
  slice_head(n = 10) %>% ungroup() %>%
  mutate(field_responsible = field_responsible(last_name_sim, first_name_sim, dob_sim, type),
         across(ends_with("_sim") | match_score, \(x) round(x, 3))) %>%
  select(type, corruption_rate, record_id_a, record_id_b, last_name_sim,
         first_name_sim, dob_sim, match_score, field_responsible, cause,
         blocked_out = same_block, error_at_chosen_threshold = is_error) %>%
  mutate(blocked_out = !blocked_out)
print(tab_4a_list, n = Inf)
write_csv(tab_4a_list, file.path(dir_post, "t4a_errors_listed.csv"))

# Cause counts: actual errors at the chosen threshold (all rates), and the
# near-miss cases in the two lists
tab_4a_causes <- bind_rows(
  diag_pool %>% filter(is_error) %>% count(type, cause, name = "n") %>%
    mutate(set = "actual errors at chosen threshold (3 rates)"),
  tab_4a_list %>% count(type, cause, name = "n") %>%
    mutate(set = "the 10 + 10 listed near-misses")
) %>% select(set, type, cause, n)
print(tab_4a_causes)
write_csv(tab_4a_causes, file.path(dir_post, "t4a_error_causes.csv"))

final_links <- final$det$matches %>% select(record_id_a, record_id_b) %>%
  bind_rows(final$pairs %>% filter(match_score >= CHOSEN_T) %>% select(record_id_a, record_id_b))
truth <- sim$key %>% transmute(record_id_a = trs_record_id, record_id_b = tea_record_id)
all_scored <- all_pairs %>% add_score(MU_W)

# =============================================================================
# 4b. Downstream effect: count of people in both TRS and TEA
# =============================================================================

ev_final <- evaluate(final_links, sim$key)
tab_4b <- tibble(
  true_count = nrow(sim$key),
  linked_count = ev_final$links,
  false_positives_add = ev_final$fp,
  false_negatives_remove = ev_final$fn,
  net_bias = ev_final$links - nrow(sim$key),
  trs_linked_more_than_once = sum(duplicated(final_links$record_id_a)),
  tea_linked_more_than_once = sum(duplicated(final_links$record_id_b))
)
print(tab_4b)
write_csv(tab_4b, file.path(dir_post, "t4b_count_bias.csv"))

# Same calculation across corruption rates (final pipeline)
tab_4b_rates <- imap_dfr(sims, \(s, r) {
  res <- run_linkage(s, MU_W, block = TRUE, strict = FALSE, threshold = CHOSEN_T)
  evaluate(res$combined, s$key) %>%
    mutate(corruption_rate = as.numeric(r), true_count = 100,
           net_bias = links - 100, .before = 1)
})
print(tab_4b_rates)
write_csv(tab_4b_rates, file.path(dir_post, "t4b_count_bias_by_rate.csv"))

# =============================================================================
# 4c. Deterministic only vs. what the probabilistic step adds  (+ report table)
# =============================================================================

det_links  <- select(final$det$matches, record_id_a, record_id_b)
prob_links <- final$pairs %>% filter(match_score >= CHOSEN_T) %>% select(record_id_a, record_id_b)
truth_left <- truth %>% filter(record_id_a %in% final$det$remaining_a$record_id)

tab_report <- bind_rows(
  evaluate(det_links, sim$key) %>% mutate(step = "Deterministic rules only"),
  # probabilistic step judged against the true matches still unlinked after the rules
  evaluate(prob_links, sim$key %>% filter(trs_record_id %in% truth_left$record_id_a)) %>%
    mutate(step = "Probabilistic step (on records left by the rules)"),
  evaluate(final_links, sim$key) %>% mutate(step = "Combined")
) %>% select(step, links, tp, fp, fn, precision, recall, f1)
print(tab_report)
write_csv(tab_report, file.path(dir_post, "t4c_report_table.csv"))

# Same across rates
tab_4c_rates <- imap_dfr(sims, \(s, r) {
  res <- run_linkage(s, MU_W, block = TRUE, strict = FALSE, threshold = CHOSEN_T)
  d <- evaluate(select(res$det$matches, record_id_a, record_id_b), s$key)
  cmb <- evaluate(res$combined, s$key)
  tibble(corruption_rate = as.numeric(r),
         det_precision = d$precision, det_recall = d$recall,
         prob_true_added = cmb$tp - d$tp, prob_false_added = cmb$fp - d$fp,
         combined_precision = cmb$precision, combined_recall = cmb$recall)
})
print(tab_4c_rates)
write_csv(tab_4c_rates, file.path(dir_post, "t4c_by_rate.csv"))

# =============================================================================
# 4d. (Optional) EM estimate of m and u, without the answer key
# =============================================================================
# Fellegi-Sunter mixture with conditional independence across fields, binary
# agreement vectors, fit on all 250,000 pairs. Starting values are generic
# (m = 0.9, u = 0.1, p = 0.01); the key is used only afterwards to compare.

fs_em <- function(G, p = 0.01, m = rep(0.9, ncol(G)), u = rep(0.1, ncol(G)),
                  tol = 1e-10, max_iter = 1000) {
  G <- as.matrix(G) * 1
  for (it in seq_len(max_iter)) {
    lm <- G %*% log(m) + (1 - G) %*% log(1 - m)
    lu <- G %*% log(u) + (1 - G) %*% log(1 - u)
    w  <- p * exp(lm) / (p * exp(lm) + (1 - p) * exp(lu))   # P(match | gamma)
    p_new <- mean(w)
    m_new <- colSums(G * as.vector(w)) / sum(w)
    u_new <- colSums(G * (1 - as.vector(w))) / sum(1 - w)
    done <- max(abs(c(p_new - p, m_new - m, u_new - u))) < tol
    p <- p_new; m <- m_new; u <- u_new
    if (done) break
  }
  list(p = p, m = m, u = u, iter = it, posterior = as.vector(w))
}

em <- fs_em(g)
tab_4d <- mu %>% select(field, m_key = m, u_key = u, weight_key = log_m_over_u) %>%
  mutate(m_em = em$m, u_em = em$u, weight_em = log(em$m / em$u),
         weight_key_norm = weight_key / sum(weight_key),
         weight_em_norm  = weight_em / sum(weight_em))
print(tab_4d)
cat("EM iterations:", em$iter, " estimated match share p =", signif(em$p, 3),
    " (true share = ", 100 / nrow(all_pairs), ")\n")
write_csv(tab_4d, file.path(dir_post, "t4d_em_vs_key.csv"))

EM_W <- setNames(tab_4d$weight_em, tab_4d$field)
tab_4d_perf <- bind_rows(
  evaluate(run_linkage(sim, MU_W, CHOSEN_T, block = TRUE, strict = FALSE)$combined, sim$key) %>%
    mutate(weights = "log(m/u) from answer key"),
  evaluate(run_linkage(sim, EM_W, CHOSEN_T, block = TRUE, strict = FALSE)$combined, sim$key) %>%
    mutate(weights = "log(m/u) from EM (no key)")
) %>% mutate(em_p = em$p, em_iterations = em$iter)
print(tab_4d_perf)
write_csv(tab_4d_perf, file.path(dir_post, "t4d_em_performance.csv"))

# =============================================================================
# 5. Who is linked less reliably? Errors by last-name family (no records posted)
# =============================================================================
# TEA spells some surnames several ways (Smith/Smithe/Smyth, Johnson/Jonson),
# so unrelated people in those families score closer together.

family <- function(x) case_when(x %in% c("smith", "smithe", "smyth") ~ "Smith family",
                                x %in% c("johnson", "jonson") ~ "Johnson family",
                                TRUE ~ "other surnames")
near_miss <- all_scored %>%
  filter(!truth) %>%
  mutate(fam = family(sim$trs$last_name_std[match(record_id_a, sim$trs$record_id)])) %>%
  group_by(fam) %>%
  summarise(nonmatch_pairs = n(),
            share_last_name_sim_ge_0.9 = mean(last_name_sim >= 0.9),
            mean_score = mean(match_score),
            max_score = max(match_score), .groups = "drop")
print(near_miss)
write_csv(near_miss, file.path(dir_post, "t5_surname_families.csv"))

# Session details for the data note
writeLines(capture.output(sessionInfo()), file.path(dir_post, "sessionInfo.txt"))
cat("\nDone. Chosen threshold:", CHOSEN_T, "\n")
