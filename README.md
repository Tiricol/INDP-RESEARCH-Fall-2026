# Replicating Oh & Schuler (*TACL* 2023) on Legacy (2023) and Corrected (2025) Natural Stories Data

This repository provides a complete, standalone statistical evaluation pipeline replicating the self-paced reading (SPR) psycholinguistic benchmarks ($\Delta\text{LL}$, Delta Log-Likelihood) across the GPT-2 model family (124M–1.5B) reported in **Oh & Schuler (*TACL* 2023)**, alongside a controlled companion evaluation on the **2025 corrected Natural Stories release**.

## Key Replication & Methodological Notes

1. **Legacy (2023) vs. Corrected (2025) SPR Releases**
   * **2023 Legacy Pipeline (`pipeline/Oh_Schuler_pipeline_rep.R` / `Oh_Schuler_Replication.Rmd`)**: Evaluates models on the archived `naturalstories.evmeasures` dataset used in Oh & Schuler (2023), reproducing their published $\Delta\text{LL}$ benchmarks to two decimal places (`613.31`, `599.78`, `561.25`, `499.50`).
   * **2025 Corrected Pipeline (`pipeline/Oh_Schuler_pipeline_rep_2025.R` / `Oh_Schuler_Replication_2025.Rmd`)**: Applies the identical LME specification to the updated `naturalstories/processed_RTs.tsv` release (which fixes legacy word-zone misalignments). Adapting to the 2025 schema incorporates four adjustments:
     * **Trial Deduplication**: Deduplicating participant-token trials via `distinct(WorkerId, item, zone, .keep_all = TRUE)` (`768,725` filtered observations).
     * **PTB Sentence Boundary Reconstruction**: Reconstructing exact sentence IDs (`1..485`), within-sentence positions, and boundary flags (`data/official_sent_bounds.tsv`, pre-generated via `pipeline/build_official_sent_bounds.py` from the upstream Natural Stories aligned Penn Treebank parses `all-parses-aligned.txt.penn`).
     * **Master Token & Length Alignment**: Merging the 10,256 `.whole` tokens from `naturalstories/words.tsv` (ASCII-normalized as `whole_clean`) with `official_sent_bounds.tsv` to recover `word_type` random-effect levels and orthographic character lengths (`nchar(whole_clean)`).
     * **Modulo-4 Index Alignment**: Accounting for 1-indexed sentence IDs (`1..485`) in `official_sent_bounds.tsv` vs. 0-indexed `sentid` (`0..484`) in `evmeasures`.

2. **Undocumented Modulo-4 Partitioning (`ModelBlocks`)**
   * Oh & Schuler (2023) partition data into 50% Exploratory and 50% Held-out subsets via [`ModelBlocks` (`partition.py`)](https://github.com/modelblocks/modelblocks-release/blob/master/resource-regression/scripts/partition.py).
   * Auditing `partition.py` reveals that zero-indexed lexicographical factor compaction (`.astype('category').cat.codes`) is applied **after** behavioral filtering:

$$\mathrm{is\_exp} = \bigl(\mathrm{cat\_codes}(\mathrm{subject}) + \mathrm{cat\_codes}(\mathrm{sentid})\bigr) \bmod 4 \in \{0, 1\}$$

   * Replicating post-filter compaction (`cat_codes_mod4`) recovers the exact `384,905` exploratory observations on the 2023 dataset (`383,974` on the 2025 dataset). Omitting post-filter compaction (`raw_sentid_mod4`) alters exploratory-set membership and shifts $\Delta\text{LL}$ downward by **9.08–18.67 points** on the 2023 data and **40.99–54.62 points** on the 2025 data (where exploratory-set overlap drops to `54.09%`). Both schemes are benchmarked side-by-side.

3. **Upstream Surprisal Extraction (`get_llm_surprisal.py` & `NLPScholar` Equivalence)**
   * Word-level surprisals (`data/oh_gpt2_*_word_surp.tsv`, 10,256 `.whole` tokens with attached punctuation) were extracted using Oh & Schuler's official script ([`get_llm_surprisal.py`](https://github.com/byungdoh/llm_surprisal)) with a story-level sliding context window.
   * Equivalent 10,256-word outputs can be generated in **`NLPScholar`** via its two-stage YAML workflow:
     1. **`evaluate` YAML**: Run forward inference on story texts to output raw BPE subword-level predictions.
     2. **`analyze` YAML**: Configure `punctuation: previous`, `save: by_word`, and `word_summary: sum` to attach punctuation to its preceding host word and sum subword surprisals across each `.whole` word span.

## Repository Structure

```text
.
├── README.md
├── pipeline/                            # Core preprocessing, replication scripts & PDF reports
│   ├── build_official_sent_bounds.py    # Provenance script for extracting PTB sentence boundaries
│   ├── Oh_Schuler_pipeline_rep.R        # Fits & caches 10 LME models on 2023 evmeasures
│   ├── Oh_Schuler_Replication.Rmd       # R Markdown report for 2023 exact replication
│   ├── Oh_Schuler_eva.pdf               # Compiled PDF report (2023 legacy data)
│   ├── Oh_Schuler_pipeline_rep_2025.R   # Fits & caches 10 LME models on 2025 processed_RTs.tsv
│   ├── Oh_Schuler_Replication_2025.Rmd  # Companion R Markdown report for 2025 corrected data
│   └── Oh_Schuler_2025.pdf              # Compiled PDF report (2025 corrected data)
├── ev2023_split_comparison.tsv          # Cached Delta_LL & beta summary table (2023 data)
├── rt2025_split_comparison.tsv          # Cached Delta_LL & beta summary table (2025 data)
├── data/                                # Pre-extracted word-level features (10,256 presentation zones)
│   ├── official_sent_bounds.tsv         # Pre-generated PTB sentence IDs (1..485) & boundary flags
│   ├── oh_gpt2_word_surp.tsv            # GPT-2 Small (124M) word-level surprisals
│   ├── oh_gpt2_medium_word_surp.tsv     # GPT-2 Medium (355M) word-level surprisals
│   ├── oh_gpt2_large_word_surp.tsv      # GPT-2 Large (774M) word-level surprisals
│   └── oh_gpt2_xl_word_surp.tsv         # GPT-2 XL (1.5B) word-level surprisals
├── naturalstories/                      # Official Natural Stories corpus files
│   ├── words.tsv                        # Master token-to-zone alignment table
│   ├── naturalstories.evmeasures        # [Not uploaded due to GitHub file-size limits]*
│   └── processed_RTs.tsv                # [Not uploaded due to GitHub file-size limits]*
├── models_ev2023/                       # [Not uploaded due to GitHub file-size limits]*
└── models_rt2025/                       # [Not uploaded due to GitHub file-size limits]*
```

> **\*Note on Large Files:** Due to GitHub file-size limits, `naturalstories.evmeasures`, `processed_RTs.tsv`, and the fitted `.rds` LME model caches (`models_ev2023/` and `models_rt2025/`) are currently omitted from this repository. Alternative external hosting (e.g., GitHub Releases / OSF / Google Drive) is being arranged.

## Dependencies

* **R** ($\ge$ 4.2.0) with packages: `tidyverse` (`dplyr`, `readr`, `tidyr`), `lme4`, `knitr`, `rmarkdown`
* Optional (for knitting PDF reports): `tinytex` (`tinytex::install_tinytex()`)
* Optional (only if regenerating `data/official_sent_bounds.tsv` from upstream PTB parses): **Python 3** with `pandas`

Install required R packages via:

```r
install.packages(c("tidyverse", "lme4", "knitr", "rmarkdown"))
```

## How to Reproduce

Place `naturalstories.evmeasures` and `processed_RTs.tsv` inside `naturalstories/`. Because fitted `lmerMod` caches (`.rds`) are large and omitted from GitHub, run each standalone `.R` script once from the repository root to fit and cache all 10 models locally (~25–30 minutes per dataset), then render the corresponding `.Rmd` report (~15 seconds):

### 0. (Optional) Regenerate Official PTB Sentence Boundaries

`data/official_sent_bounds.tsv` is already pre-generated and ready to use. You only need to run `build_official_sent_bounds.py` if you download `parses/penn/all-parses-aligned.txt.penn` from the official [Natural Stories repository](https://github.com/languageMIT/naturalstories) into `naturalstories/` and wish to rebuild the mapping from scratch:

```bash
python pipeline/build_official_sent_bounds.py
```

### 1. Exact Replication of Oh & Schuler (2023 Legacy Data)

```bash
# Step 1: Fit Baseline + 4 GPT-2 LME models across both splits -> models_ev2023/
Rscript pipeline/Oh_Schuler_pipeline_rep.R

# Step 2: Render the 2023 replication report to PDF
Rscript -e "rmarkdown::render('pipeline/Oh_Schuler_Replication.Rmd', output_format = 'pdf_document')"
```

### 2. Companion Evaluation on Corrected 2025 Natural Stories Data

```bash
# Step 1: Fit Baseline + 4 GPT-2 LME models on 2025 processed_RTs.tsv -> models_rt2025/
Rscript pipeline/Oh_Schuler_pipeline_rep_2025.R

# Step 2: Render the 2025 companion report to PDF
Rscript -e "rmarkdown::render('pipeline/Oh_Schuler_Replication_2025.Rmd', output_format = 'pdf_document')"
```

## Benchmark Summary

All models are fit on the 50% Exploratory Set via Maximum Likelihood (`REML = FALSE`) with correlated by-participant random slopes and crossed random intercepts for `word_type` and `subj_sent`:

### Table 1: 2023 Legacy Data (`naturalstories/naturalstories.evmeasures`)

$N_{\text{total}} = 770,102$ *filtered rows;* $N_{\text{exp}} = 384,905$ *(`cat_codes_mod4`) vs.* $384,974$ *(`raw_sentid_mod4`), overlap `70.31%`.*

| Model Variant | Oh & Schuler (2023) | Replicated (`cat_codes_mod4`) | Uncompacted (`raw_sentid_mod4`) | Shift (`Cat - Raw`) |
| ----- | ----- | ----- | ----- | ----- |
| **GPT-2 Small (124M)** | 613.31 | **613.31** | 604.23 | +9.08 |
| **GPT-2 Medium (355M)** | 599.78 | **599.78** | 581.11 | +18.67 |
| **GPT-2 Large (774M)** | 561.25 | **561.25** | 550.13 | +11.12 |
| **GPT-2 XL (1.5B)** | 499.50 | **499.50** | 487.30 | +12.20 |

### Table 2: 2025 Corrected Data (`naturalstories/processed_RTs.tsv`)

$N_{\text{total}} = 768,725$ *filtered rows;* $N_{\text{exp}} = 383,974$ *(`cat_codes_mod4`) vs.* $384,729$ *(`raw_sentid_mod4`), overlap `54.09%`.*

| Model Variant | 2025 `cat_codes_mod4` | 2025 `raw_sentid_mod4` | Shift (`Cat - Raw`) | Standardized $\beta_{\text{surp}}$ (`cat_codes`) |
| ----- | ----- | ----- | ----- | ----- |
| **GPT-2 Small (124M)** | **186.90** | 136.40 | +50.50 | 0.007919 |
| **GPT-2 Medium (355M)** | **181.65** | 127.03 | +54.62 | 0.007868 |
| **GPT-2 Large (774M)** | **146.60** | 104.14 | +42.46 | 0.007015 |
| **GPT-2 XL (1.5B)** | **130.07** | 89.08 | +40.99 | 0.006377 |

**Key Takeaways:**

1. **Exact Benchmark Replication**: `cat_codes_mod4` reproduces Oh & Schuler's (2023) published $\Delta\text{LL}$ numbers on the archived 2023 dataset with zero discrepancy (`0.00`).
2. **Effect of the 2025 Alignment Fix**: Evaluating current-word ($w_t$) surprisal on the corrected 2025 release reduces absolute $\Delta\text{LL}$ from `613.31–499.50` to `186.90–130.07`, highlighting how legacy word-zone misalignments inflated apparent $w_t$ predictive power (likely by conflating spillover effects from $w_{t-1}$).
3. **Robustness of Inverse Scaling**: Despite substantial shifts across corpus versions and partitioning schemes, the monotonic inverse scaling trend (**GPT-2 Small > Medium > Large > XL**) holds across every experimental condition.

## References

* Byung-Doh Oh and William Schuler. 2023. Why Does Surprisal From Larger Transformer-Based Language Models Provide a Poorer Fit to Human Reading Times? *Transactions of the Association for Computational Linguistics*, 11:336–350. https://doi.org/10.1162/tacl_a_00548
* Richard Futrell, Edward Gibson, Harry J. Tily, Idan Blank, Anastasia Vishnevetsky, Steven T. Piantadosi, and Evelina Fedorenko. 2021. The Natural Stories corpus: A reading-time corpus of English texts containing rare syntactic constructions. *Language Resources and Evaluation*, 55:63–77. https://doi.org/10.1007/s10579-020-09503-7
