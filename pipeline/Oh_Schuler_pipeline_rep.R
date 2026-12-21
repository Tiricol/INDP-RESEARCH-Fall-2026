suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
  library(lme4)
})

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

words_path <- resolve_file(root_dirs, c("naturalstories/words.tsv", "words.tsv"))
ev_path    <- resolve_file(root_dirs, c("naturalstories/naturalstories.evmeasures", "naturalstories.evmeasures"))

# Create directory to store the 10 fitted lmerMod objects (.rds)
model_dir  <- file.path(repo_root, "models_ev2023")
dir.create(model_dir, showWarnings = FALSE, recursive = TRUE)

# Whether to refit and overwrite existing .rds files (FALSE = load cached .rds if present)
OVERWRITE_RDS <- FALSE

cat("=== 1. Load `words.tsv` & 2023 `naturalstories.evmeasures` ===\n")
df_gold <- read_tsv(words_path, col_names = c("id", "word_text"), quote = "", show_col_types = FALSE) %>%
  filter(grepl("\\.whole$", id)) %>%
  separate(id, into = c("item", "word_pos", "type"), sep = "\\.", convert = TRUE) %>%
  select(item, word_pos, whole_gold = word_text) %>%
  arrange(item, word_pos)

df_ev <- read_delim(ev_path, delim = " ", quote = "", show_col_types = FALSE)

df_filtered <- df_ev %>%
  filter(
    correct > 4,
    fdur > 100 & fdur < 3000,
    startofsentence == 0,
    endofsentence == 0
  ) %>%
  inner_join(df_gold, by = c("item", "zone" = "word_pos"))

# Build lexicographically sorted subject index for Split A
subj_lookup <- df_filtered %>%
  distinct(subject) %>%
  arrange(subject) %>%
  mutate(subject_id_num = row_number() - 1L)

# Generate boolean exploratory-set masks for both partition schemes on filtered data
df_all <- df_filtered %>%
  left_join(subj_lookup, by = "subject") %>%
  mutate(
    # Split A: Raw sentid (0~484 without post-filter compaction) + sorted subject index
    is_exp_raw_sentid = ((subject_id_num + as.integer(sentid)) %% 4L) %in% c(0L, 1L),

    # Split B: Strict post-filter cat_codes compaction (replicates ModelBlocks partition.py)
    is_exp_cat_codes  = ((cat_codes(subject) + cat_codes(sentid)) %% 4L) %in% c(0L, 1L)

    # [Optional] To compare mod 2 vs. mod 4 instead, replace the line above with:
    # is_exp_mod2 = ((cat_codes(subject) + cat_codes(sentid)) %% 2L) == 0L
  )

cat(sprintf("-> Total filtered rows: %d (OH paper: 770,102)\n", nrow(df_all)))
cat(sprintf("-> [Split A: raw_sentid_mod4] Exploratory rows: %d\n", sum(df_all$is_exp_raw_sentid)))
cat(sprintf("-> [Split B: cat_codes_mod4]  Exploratory rows: %d (OH paper: 384,905)\n", sum(df_all$is_exp_cat_codes)))
cat(sprintf("-> Overlap between Split A & Split B exploratory sets: %.2f%%\n",
            100 * mean(df_all$is_exp_raw_sentid == df_all$is_exp_cat_codes)))

# Pre-load word-level surprisal for the four GPT-2 variants (`key` used for clean .rds filenames)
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
  df_gold %>% select(item, word_pos) %>% mutate(surp = df_w$llmsurp)
})
names(surp_tables) <- sapply(models_cfg, `[[`, "label")

ctrl <- lmerControl(optimizer = "bobyqa", calc.derivs = FALSE, optCtrl = list(maxfun = 2e5))

splits_to_run <- list(
  "raw_sentid_mod4" = df_all %>% filter(is_exp_raw_sentid),
  "cat_codes_mod4"  = df_all %>% filter(is_exp_cat_codes)
)

all_results <- list()

for (sp_name in names(splits_to_run)) {
  cat(sprintf("\n======================================================\n"))
  cat(sprintf("=== Running Split Scheme: %s (%d rows) ===\n", sp_name, nrow(splits_to_run[[sp_name]])))
  cat(sprintf("======================================================\n"))

  df_sub <- splits_to_run[[sp_name]] %>%
    mutate(
      log_RT        = log(fdur),
      word_type     = as.factor(word),
      subj_sent     = as.factor(paste0(subject, "_", sentid)),
      WorkerId      = as.factor(subject),
      z_length      = as.numeric(scale(wlen)),
      z_in_sent_pos = as.numeric(scale(sentpos))
    )

  # 1. Fit or load Baseline LME model and save .rds
  base_rds_path <- file.path(model_dir, sprintf("base_%s.rds", sp_name))
  if (OVERWRITE_RDS || !file.exists(base_rds_path)) {
    cat(sprintf("-> Fitting Baseline LME & saving to %s ...\n", basename(base_rds_path)))
    m_base <- lmer(
      log_RT ~ z_length + z_in_sent_pos +
        (1 + z_length + z_in_sent_pos | WorkerId) +
        (1 | word_type) + (1 | subj_sent),
      data = df_sub, REML = FALSE, control = ctrl
    )
    saveRDS(m_base, base_rds_path)
  } else {
    cat(sprintf("-> Loading cached Baseline LME from %s ...\n", basename(base_rds_path)))
    m_base <- readRDS(base_rds_path)
  }
  ll_base <- as.numeric(logLik(m_base))

  # 2. Sequentially fit or load the four GPT-2 Full LME models and save .rds
  for (m in models_cfg) {
    m_label       <- m$label
    m_key         <- m$key
    full_rds_path <- file.path(model_dir, sprintf("full_%s_%s.rds", m_key, sp_name))

    if (OVERWRITE_RDS || !file.exists(full_rds_path)) {
      df_fit <- df_sub %>%
        inner_join(surp_tables[[m_label]], by = c("item", "zone" = "word_pos")) %>%
        mutate(z_surprisal = as.numeric(scale(surp)))

      m_full <- lmer(
        log_RT ~ z_length + z_in_sent_pos + z_surprisal +
          (1 + z_length + z_in_sent_pos + z_surprisal | WorkerId) +
          (1 | word_type) + (1 | subj_sent),
        data = df_fit, REML = FALSE, control = ctrl
      )
      saveRDS(m_full, full_rds_path)
    } else {
      m_full <- readRDS(full_rds_path)
    }

    dll  <- as.numeric(logLik(m_full)) - ll_base
    beta <- fixef(m_full)[["z_surprisal"]]
    cat(sprintf("   %-20s | Delta_LL = %.2f | beta = %.6f | [%s]\n",
                m_label, dll, beta, basename(full_rds_path)))

    all_results[[length(all_results) + 1L]] <- tibble(
      Split_Scheme = sp_name,
      N_Exp_Rows   = nrow(df_sub),
      Model        = m_label,
      DLL          = round(dll, 2),
      Beta         = signif(beta, 4),
      RDS_File     = basename(full_rds_path)
    )

    # Free memory held by the large lmerMod object before fitting the next model
    rm(m_full)
    gc(verbose = FALSE)
  }

  rm(m_base)
  gc(verbose = FALSE)
}

df_res <- bind_rows(all_results)
df_wide <- df_res %>%
  select(Split_Scheme, Model, DLL) %>%
  pivot_wider(names_from = Split_Scheme, values_from = DLL) %>%
  mutate(Diff = round(cat_codes_mod4 - raw_sentid_mod4, 2))

out_cmp <- file.path(repo_root, "ev2023_split_comparison.tsv")
write_tsv(df_res, out_cmp)

cat("\n================ Side-by-Side Delta_LL Comparison Across Partition Schemes ================\n")
# Print as data.frame so two-decimal precision (e.g., 613.31, 599.78) is not rounded by tibble
print(as.data.frame(df_wide), row.names = FALSE)
cat(sprintf("\n[Done] All 10 .rds models saved to: %s\n", model_dir))
cat(sprintf("[Done] Summary table saved to: %s\n", out_cmp))
