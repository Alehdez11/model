#!/usr/bin/env Rscript
# Run from the repository root in RStudio. No Spark required.
library(DBI)
library(bigrquery)
library(tidyverse)
source('utils.R')
run_main <- function(config_file='default_config.json') {
  # 1. Configuration and connection
  cfg <- init(config_file)
  con <- get_bq_connection(project_id=cfg$billing_project)
  on.exit(DBI::dbDisconnect(con),add=TRUE)
  # 2. Preflight (no data written)
  preflight_g2(con,cfg)
  if(exists_table(con,cfg$output_table_name)) stop('Output already exists: ',cfg$output_table_name)
  check_columns(con,cfg$inquiry2subscriber_table_name,c('isub_cde','rsub_base_cde','rsub_sfx_cde'))
  if(!file.exists(cfg$stratified_sampling_index_file_path)) stop('Generate sampling index or supply existing RDS first.')
  sampling <- prepare_sampling_query(cfg,readRDS(cfg$stratified_sampling_index_file_path))
  cfg <- sampling$cfg
  print(sampling$index)
  p <- cfg$source_project
  check_columns(con,paste0(p,'.oltdb.oltdb_personal_addr_cleartext'),c('rqst_id','rqst_date','perm_id','file_src','fulfillment_id','obs_date','prdt_cde'))
  check_columns(con,paste0(p,'.oltdb.oltdb_event_input_cleartext'),c('rqst_id','rqst_date','file_src','fulfillment_id','obs_date','isub_cde','frst_nme','midl_nme','last_nme','ssn_log_dsc','age_inp_dsc','addr_line1_txt','addr_hse_num','geog_dir_cde','str_nme','addr_str_typ_cde','apt_num','city_nme','state_cde','zip_cde','zip_extnd_cde','phn_area_cde','phn_xchng_num','phn_sfx_num'))
  for(i in 1:4) check_columns(con,paste0(p,'.g2.credit_inq_',i),c('isub_cde','inq_tsp'))
  check_columns(con,paste0(p,'.common.inquiry_subcode'),c('inq_sub_cde','sub_lng_nme','upd_tsp'))
  message('Intermediate prefix: ',cfg$table_name)
  # 3. Extract and merge. Refuse stale intermediate tables rather than silently reuse.
  stages <- c(oltdb_extract='_oltdb_extract',g2_extract='_g2_extract',merge='_inq_g2_mrgd')
  if(any(vapply(paste0(cfg$table_name,stages),function(x) exists_table(con,x),logical(1)))) stop('Intermediate table exists; choose a fresh table_prefix or inspect prior run.')
  for(stage in names(stages)) run_sql(con,cfg,stage)
  # 4. Audit the merged population before sampling
  merged <- paste0(cfg$table_name,'_inq_g2_mrgd')
  audit <- DBI::dbGetQuery(con,sprintf('SELECT COUNT(*) AS n, COUNT(DISTINCT rqst_id) AS requests, COUNT(DISTINCT acct_id) AS accounts, COUNTIF(date_delta!=0) AS date_errors, COUNTIF(supr_rsn_frd>0) AS suppressions FROM `%s`',merged))
  print(audit)
  if(as.numeric(audit$n)==0 || audit$n!=audit$requests || audit$n!=audit$accounts || audit$date_errors!=0) stop('Merge audit failed')
  available <- DBI::dbGetQuery(con,sprintf('SELECT trade_lob,cvtg03_tier,COUNT(*) AS available FROM `%s` GROUP BY 1,2',merged))
  print(merge(sampling$index,available,by=c('trade_lob','cvtg03_tier'),all.x=TRUE))
  # 5. Sample + all qualifying suppressions
  run_sql(con,cfg,'sampling')
  final <- DBI::dbGetQuery(con,sprintf('SELECT COUNT(*) AS n, COUNT(DISTINCT rqst_id) AS requests, COUNT(DISTINCT acct_id) AS accounts, COUNTIF(supr_rsn_frd>0) AS suppressions FROM `%s`',cfg$output_table_name))
  print(final)
  if(final$n!=final$requests || final$n!=final$accounts || final$suppressions!=audit$suppressions || final$n==0) stop('Final audit failed; retained tables for inspection.')
  # 6. Record execution metadata
  update_table_index(con,cfg)
  # 7. Optional cleanup: only exact intermediate names, after successful checks
  if(isTRUE(cfg$cleanup)) for(suffix in stages) DBI::dbExecute(con,sprintf('DROP TABLE IF EXISTS `%s`',paste0(cfg$table_name,suffix)))
  message('Success: ',cfg$output_table_name)
  invisible(list(config=cfg,merge_audit=audit,final_audit=final,quotas=sampling$index))
}
# In RStudio: source('main.R'); result <- run_main()
if(sys.nframe()==0L) { args <- commandArgs(trailingOnly=TRUE); run_main(if(length(args)) args[1] else 'default_config.json') }
