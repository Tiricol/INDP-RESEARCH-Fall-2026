# ==============================================================================
# Oh_Schuler_pipeline_rep_2025.R
# Evaluates Oh & Schuler (2023) LME pipeline on 2025 corrected `processed_RTs.tsv`
# Compares Split A (`raw_sentid_mod4`) vs. Split B (`cat_codes_mod4`) across GPT-2
# ==============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
  library(lme4)
})

# Zero-indexed radix factor encoding (replicates ModelBlocks partition.py cat.codes)
cat_codes <- function(x) {
  u <- sort(unique(x), method = "radix")
  match(x, u) - 1L
}

resolve_file <- function(dirs, candidates) {
  grid  <- expand.grid(cand = candidates, dir = dirs, stringsAsFactors = FALSE)
  paths <- ifelse(grid$dir == ".", grid$cand, file.path(grid$dir, grid$cand))
  hit   <- paths[file.exists(paths)]
  if (length(hit) == 0) {
    stop(paste(
      "Missing file:", paste(candidates, collapse = " or "),
      "\nSearched in:", paste(dirs, collapse = ", ")
    ))
  }
  hit[1]
}

# Automatically detect repository root whether run from repo root or inside pipeline/
repo_root <- if (file.exists("naturalstories/words.tsv") || dir.exists("data")) {
  "."
} else if (file.exists("../naturalstories/words.tsv") || dir.exists("../data")) {
  ".."
} else {
  "/Users/chenyanze/NS-analysis"
}

root_dirs <- unique(c(repo_root, ".", "..", "/Users/chenyanze/NS-analysis"))
data_dirs <- unique(c(
  file.path(repo_root, "data"),
  "data", "../data", "surprisals", "../surprisals", ".", "..",
  "/Users/chenyanze/NS-analysis/data",
  "/Users/chenyanze/NS-analysis",
  "/Users/chenyanze/NLPScholar"
))

words_path  <- resolve_file(root_dirs, c("naturalstories/words.tsv", "words.tsv"))
bounds_path <- resolve_file(data_dirs, "official_sent_bounds.tsv")
rt_path     <- resolve_file(root_dirs, c(
  "naturalstories/processed_RTs.tsv",
  "naturalstories/naturalstories_RTS/processed_RTs.tsv",
  "naturalstories/naturalstories_RTs/processed_RTs.tsv",
  "processed_RTs.tsv"
))

model_dir   <- file.path(repo_root, "models_rt2025")
out_tsv     <- file.path(repo_root, "rt2025_split_comparison.tsv")
dir.create(model_dir, showWarnings = FALSE, recursive = TRUE)

# Whether to refit and overwrite existing .rds files (FALSE = load cached .rds if present)
OVERWRITE_RDS <- FALSE
ctrl <- lmerControl(optimizer = "bobyqa", calc.derivs = FALSE, optCtrl = list(maxfun = 2e5))

cat("=== 1. Read `words.tsv` and merge official PTB sentence boundaries ===\n")
df_bounds <- read_tsv(bounds_path, show_col_types = FALSE) %>%
  mutate(
    is_sent_initial = as.logical(is_sent_initial),
    is_sent_final   = as.logical(is_sent_final)
  ) %>%
  group_by(item, zone) %>%
  summarise(
    sent_id         = first(official_sent_id),     # Official global sentence ID (1 ~ 485)
    in_sent_pos     = first(official_in_sent_pos), # Official in-sentence word position
    sent_len        = first(official_sent_len),    # Official sentence length
    is_sent_initial = any(is_sent_initial),
    is_sent_final   = any(is_sent_final),
    .groups         = "drop"
  ) %>%
  arrange(item, zone)

df_gold <- read_tsv(words_path, col_names = c("id", "word_text"), quote = "", show_col_types = FALSE) %>%
  filter(grepl("\\.whole$", id)) %>%
  separate(id, into = c("item", "word_pos", "type"), sep = "\\.", convert = TRUE) %>%
  select(item, word_pos, whole_gold = word_text) %>%
  arrange(item, word_pos) %>%
  mutate(
    whole_clean = gsub("\\s+", "", whole_gold),
    whole_clean = gsub("[\u2018\u2019`]", "'", whole_clean),
    whole_clean = gsub("[\u201c\u201d]", "\"", whole_clean),
    whole_clean = gsub("\u00e9", "e", whole_clean)
  ) %>%
  inner_join(df_bounds, by = c("item", "word_pos" = "zone")) %>%
  arrange(item, word_pos)

stopifnot(nrow(df_gold) == 10256)
cat(sprintf("Loaded words.tsv with official PTB bounds: %d stories, %d words, %d sentences.\n",
            n_distinct(df_gold$item), nrow(df_gold), n_distinct(df_gold$sent_id)))


cat("\n=== 2. Read pre-computed word-level surprisals across GPT-2 scales ===\n")
models_cfg <- list(
  list(key = "gpt2s",  label = "GPT-2 Small (124M)",  word = c("oh_gpt2_word_surp.tsv", "oh_gpt2_small_word_surp.tsv")),
  list(key = "gpt2m",  label = "GPT-2 Medium (355M)", word = "oh_gpt2_medium_word_surp.tsv"),
  list(key = "gpt2l",  label = "GPT-2 Large (774M)",  word = "oh_gpt2_large_word_surp.tsv"),
  list(key = "gpt2xl", label = "GPT-2 XL (1.5B)",     word = "oh_gpt2_xl_word_surp.tsv")
)

surp_tables <- lapply(models_cfg, function(m) {
  w_path <- resolve_file(data_dirs, m$word)
  df_w   <- read_tsv(w_path, quote = "", show_col_types = FALSE)
  stopifnot(nrow(df_w) == 10256)

  df_gold %>%
    select(item, word_pos) %>%
    mutate(surp = df_w$llmsurp) %>%
    group_by(item) %>%
    arrange(word_pos, .by_group = TRUE) %>%
    mutate(surp_prev = lag(surp, n = 1L)) %>%
    ungroup()
})
names(surp_tables) <- sapply(models_cfg, `[[`, "label")


cat("\n=== 3. Integrate 2025 RTs, filter (`correct > 4`), and construct both partitions ===\n")
df_rt <- read_tsv(rt_path, quote = "", show_col_types = FALSE)

df_filtered <- df_rt %>%
  distinct(WorkerId, item, zone, .keep_all = TRUE) %>%
  inner_join(df_gold, by = c("item", "zone" = "word_pos")) %>%
  filter(
    correct > 4,
    RT > 100 & RT < 3000,
    !is_sent_initial & !is_sent_final
  )

subj_lookup <- df_filtered %>%
  distinct(WorkerId) %>%
  arrange(WorkerId) %>%
  mutate(subject_id_num = row_number() - 1L)

data_all <- df_filtered %>%
  left_join(subj_lookup, by = "WorkerId") %>%
  mutate(
    # Split A: Uncompacted 0-indexed global sentence ID (sent_id - 1: 0 ~ 484)
    is_exp_raw_sentid = ((subject_id_num + (as.integer(sent_id) - 1L)) %% 4L) %in% c(0L, 1L),
    # Split B: Replicated ModelBlocks post-filter cat_codes compaction
    is_exp_cat_codes  = ((cat_codes(WorkerId) + cat_codes(sent_id)) %% 4L) %in% c(0L, 1L)
  )

cat(sprintf("-> Total filtered rows (2025 data): %d\n", nrow(data_all)))
cat(sprintf("-> [Split A: raw_sentid_mod4] Exploratory rows: %d\n", sum(data_all$is_exp_raw_sentid)))
cat(sprintf("-> [Split B: cat_codes_mod4]  Exploratory rows: %d\n", sum(data_all$is_exp_cat_codes)))
cat(sprintf("-> Overlap between Split A & Split B exploratory sets: %.2f%%\n\n",
            100 * mean(data_all$is_exp_raw_sentid == data_all$is_exp_cat_codes)))


# === 4. Fit & Serialize 10 LME Models Across Both Partition Schemes ===
splits_to_run <- list(
  "raw_sentid_mod4" = data_all %>% filter(is_exp_raw_sentid),
  "cat_codes_mod4"  = data_all %>% filter(is_exp_cat_codes)
)

results_log <- list()

for (sp_name in names(splits_to_run)) {
  df_sub <- splits_to_run[[sp_name]] %>%
    mutate(
      log_RT        = log(RT),
      word_type     = as.factor(whole_clean),
      subj_sent     = as.factor(paste0(WorkerId, "_", sent_id)),
      WorkerId      = as.factor(WorkerId),
      z_length      = as.numeric(scale(nchar(whole_clean))),
      z_in_sent_pos = as.numeric(scale(in_sent_pos))
    )

  cat(sprintf("======================================================\n"))
  cat(sprintf("=== Running 2025 Split Scheme: %s (%d rows) ===\n", sp_name, nrow(df_sub)))
  cat(sprintf("======================================================\n"))

  base_rds <- file.path(model_dir, sprintf("base_%s.rds", sp_name))
  if (!OVERWRITE_RDS && file.exists(base_rds)) {
    cat(sprintf("-> Loading existing Baseline LME from %s ...\n", basename(base_rds)))
    m_base <- readRDS(base_rds)
  } else {
    cat(sprintf("-> Fitting Baseline LME & saving to %s ...\n", basename(base_rds)))
    m_base <- lmer(
      log_RT ~ z_length + z_in_sent_pos +
        (1 + z_length + z_in_sent_pos | WorkerId) +
        (1 | word_type) + (1 | subj_sent),
      data = df_sub, REML = FALSE, control = ctrl
    )
    saveRDS(m_base, base_rds)
  }
  ll_base <- as.numeric(logLik(m_base))
  rm(m_base); gc(verbose = FALSE)

  for (m in models_cfg) {
    full_rds <- file.path(model_dir, sprintf("full_%s_%s.rds", m$key, sp_name))
    df_fit <- df_sub %>%
      inner_join(surp_tables[[m$label]], by = c("item", "zone" = "word_pos")) %>%
      mutate(z_surprisal = as.numeric(scale(surp)))

    if (!OVERWRITE_RDS && file.exists(full_rds)) {
      m_full <- readRDS(full_rds)
    } else {
      m_full <- lmer(
        log_RT ~ z_length + z_in_sent_pos + z_surprisal +
          (1 + z_length + z_in_sent_pos + z_surprisal | WorkerId) +
          (1 | word_type) + (1 | subj_sent),
        data = df_fit, REML = FALSE, control = ctrl
      )
      saveRDS(m_full, full_rds)
    }

    dll  <- as.numeric(logLik(m_full)) - ll_base
    beta <- fixef(m_full)[["z_surprisal"]]

    cat(sprintf("   %-20s | Delta_LL = %6.2f | beta = %.6f | [%s]\n",
                m$label, dll, beta, basename(full_rds)))

    results_log[[length(results_log) + 1L]] <- tibble(
      Split_Scheme = sp_name,
      Model        = m$label,
      Exp_Rows     = nrow(df_fit),
      DLL          = round(dll, 2),
      Beta         = round(beta, 6)
    )

    rm(m_full, df_fit); gc(verbose = FALSE)
  }
  cat("\n")
}

df_res <- bind_rows(results_log)
write_tsv(df_res, out_tsv)

df_wide <- df_res %>%
  select(Split_Scheme, Model, DLL) %>%
  pivot_wider(names_from = Split_Scheme, values_from = DLL) %>%
  mutate(Diff = round(cat_codes_mod4 - raw_sentid_mod4, 2))

cat("================ 2025 Corrected Data: Delta_LL Comparison ================\n")
print(as.data.frame(df_wide), row.names = FALSE)
cat(sprintf("\n[Done] All 10 .rds models saved to: %s\n", model_dir))
cat(sprintf("[Done] Summary table saved to: %s\n", out_tsv))
