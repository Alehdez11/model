# oltdb-to-g2-data-model-generate — BigQuery + R

Migration from the supplied Spark/R screenshots. No live corporate access was available. Execute first in an authorized development dataset with a short date range. Do not run against production without permission. Data include raw personal identifiers: keep intermediate and final tables inside approved corporate storage; never export raw rows outside it.

## 1. Setup in RStudio

Unzip, open the folder as working directory (`setwd(...)`), and put your existing corporate `db_tools.R` and `bq_data_utils.R` here or configure their absolute paths in both JSON files. Do not copy the old Spark utilities. Required packages: DBI, bigrquery, tidyverse, jsonlite, glue, plus those required by your corporate authentication utilities. Use existing corporate authentication.

Edit both JSON files: set `destination_project` to your authorized writable project, `schema` to the dataset (not the project), `billing_project` to your authorized billing project (null uses corporate `get_project_id()`). Set `inquiry2subscriber_table_name` to the actual mapping output from previous migration; use full project.dataset.table if located elsewhere. The source project is already set. Dataset must exist. Keep cleanup false while validating. Keep `table_prefix` null for unique runs or set a new explicit prefix. Output name null derives from prefix. Run from repo root.

## 2. Generate the stratification index

Choose ONE method:

- Use the original `stratified_sampling_index.rds` if available and appropriate for your cohort.
- Recommended for a fresh BigQuery reference: set the desired reference period in `stratified_sampling_table_generate_default_config.json` (original 2020-01-01 to 2024-01-01; check actual available dates, start small for testing). Then execute:

```r
source('adhoc_stratified_sampling_table_generate.R')
index <- generate_index()
View(index)
sum(index$pct)
```

- Optional screenshot-based reconstruction, retaining legacy counts and recomputing percentages; not an independent BigQuery validation:

```r
source('recreate_legacy_sampling_index.R')
index <- recreate_legacy_index()
```

## 3. Main pipeline

```r
source('main.R')
result <- run_main()
result$merge_audit
result$final_audit
result$config$output_table_name
View(result$quotas)
```

CLI alternatives: `Rscript adhoc_stratified_sampling_table_generate.R` and `Rscript main.R default_config.json`.

The script checks dependencies, source columns, mapping, RDS and output path; runs three extracts/merge and sampling sequentially; verifies counts, one-to-one links, exact date, all flagged suppression rows; updates `idv3_dm_table_index`. Tables are retained by default. If a run fails, review tables and use a new prefix (no automatic deletion or stale intermediate reuse). `cleanup=true` removes only the three exact intermediates after successful validation and index update. The adhoc generator likewise retains its extract unless cleanup is true. The final table and mapping are never deleted by cleanup.

## Logic and decisions

- OLTDB: obs_date replaces data_date; union distinct of four credit inquiry tables for subscriber eligibility since 2022; original input quality filters and uniqueness. SSN/DOB/phone are cleaned exactly as observed, not exported locally.
- G2: account + acct_acty; `g2_use_obs_date=true` defaults to original temporal join using obs_date, with preflight. The previous migration had deferred this validation. If missing, stop; setting false explicitly enables the previously discussed temporary non-temporal fallback, which may multiply rows and alter labels. For this model it is especially important to validate dates before production.
- Score: `common.scrattr_esyf03`, `SAFE_CAST(partyid AS INT64)`, `SAFE_CAST(TRIM(esyf03_score) AS INT64)`, obs_date for end-of-month join; retain original cvtg03/cvtg03_tier output names for RDS compatibility. Unparseable scores are NULL and classified Unscoreable. The same risk model was confirmed by user; score range, month-end availability, duplicate party/date rows and score conversion still need live validation. Original score cutoffs preserved, including >780 without upper bound.
- Suppression: `g2.data_condition_cleartext`; codes 6,14,15,19,24,25,26; earliest flagged date; STRING_AGG sorted numerically for stable output (Spark collect_list ordering was unspecified). Labels are historical outcomes, not necessarily known at inquiry time. Avoid target leakage when using the final table for modeling.
- Merge: same person via common.Perm2Party, exact same day (not 15 days), subscriber mapping on all three codes. Keep minimum date difference then remove ambiguous requests and accounts. No arbitrary tie-break.
- Sampling: floor(pct * sample_size), RAND() per stratum without replacement, plus all `supr_rsn_frd>0`, DISTINCT. Result may differ from requested size due to floor, shortages, and additional suppressions. No redistribution or random seed (matches original sampling semantics, not identical sampled rows).
- Native BigQuery tables replace Spark Parquet/Hive. One SQL per stage, no Hive synchronization. Index table uses seven original fields as STRING, inserts only distinct new metadata; check existing schema if already present. No destructive overwrite; cleanup opt-in. Intermediate resume intentionally not automatic.
- `destination_project` intentionally left null; no permission assumed. No Spark equivalence or live BigQuery query execution could be performed here. R runtime not available in build environment, so scripts are not runtime-tested. Review the code and start with short date ranges, inspect aggregate QA before broadening. Source field types and partition requirements may necessitate changes. In particular the exact G2 temporal match and score coverage are pending.
