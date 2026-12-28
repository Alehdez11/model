# Corporate authentication is reused; no credentials are stored here.
init <- function(config_file) {
  cfg <- jsonlite::fromJSON(config_file)
  for (p in c('db_tools_path','bq_data_utils_path')) {
    if (!file.exists(cfg[[p]])) stop('Missing corporate utility: ', cfg[[p]])
    source(cfg[[p]], local=.GlobalEnv)
  }
  if (is.null(cfg$billing_project)) cfg$billing_project <- get_project_id()
  if (is.null(cfg$destination_project)) stop('Set destination_project explicitly in JSON.')
  for (p in c('source_project','billing_project','destination_project')) {
    if (length(cfg[[p]])!=1 || !grepl('^[A-Za-z0-9_-]+$',cfg[[p]])) stop('Invalid project: ',p)
  }
  if (!grepl('^[A-Za-z0-9_]+$',cfg$schema)) stop('Invalid dataset')
  dates <- as.Date(c(cfg$start_date,cfg$end_date))
  if (anyNA(dates) || dates[1]>dates[2]) stop('Invalid date range')
  cfg$start_date <- format(dates[1]); cfg$end_date <- format(dates[2])
  allowed <- c('AUTO','RETAIL','CARD','SECURED','UNSECURED','STUDENT','MORTGAGE','OTHER')
  if (!length(cfg$trade_lobs) || any(!cfg$trade_lobs %in% allowed)) stop('Invalid trade_lobs')
  if (!is.logical(cfg$g2_use_obs_date) || length(cfg$g2_use_obs_date)!=1 || is.na(cfg$g2_use_obs_date)) stop('Set g2_use_obs_date explicitly')
  if (!cfg$g2_use_obs_date) warning('G2 temporal join disabled: results may differ from Spark.')
  cfg$lobs_ <- paste(sprintf("'%s'",cfg$trade_lobs),collapse=',')
  cfg$g2_date_select <- if(cfg$g2_use_obs_date) ',obs_date' else ''
  cfg$g2_date_join <- if(cfg$g2_use_obs_date) 'AND a.obs_date=v.obs_date' else '-- AND a.obs_date=v.obs_date (pending confirmation)'
  if(is.null(cfg$table_prefix)) cfg$table_prefix <- paste0('oltdb_2_g2_',gsub('[^A-Za-z0-9_]','_',Sys.info()[['user']]),'_',format(Sys.time(),'%Y%m%d_%H%M%S'))
  cfg$table_name <- qualify(cfg$table_prefix,cfg)
  cfg$output_table_name <- qualify(if(is.null(cfg$output_table_name)) paste0(cfg$table_name,'_oltdb2g2_extract') else cfg$output_table_name,cfg)
  cfg$inquiry2subscriber_table_name <- qualify(cfg$inquiry2subscriber_table_name,cfg,restrict=FALSE)
  cfg$index_table <- qualify('idv3_dm_table_index',cfg)
  paths <- c(paste0(cfg$table_name,c('_oltdb_extract','_g2_extract','_inq_g2_mrgd')),cfg$output_table_name,cfg$inquiry2subscriber_table_name,cfg$index_table)
  if(anyDuplicated(paths)) stop('Table path collision')
  cfg
}
qualify <- function(x,cfg,restrict=TRUE) {
  p <- strsplit(x,'.',fixed=TRUE)[[1]]
  if(length(p)==1) p <- c(cfg$destination_project,cfg$schema,p)
  else if(length(p)==2) p <- c(cfg$destination_project,p)
  if(length(p)!=3 || !grepl('^[A-Za-z0-9_-]+$',p[1]) || !all(grepl('^[A-Za-z0-9_]+$',p[2:3]))) stop('Invalid table path: ',x)
  if(restrict && !all(p[1:2]==c(cfg$destination_project,cfg$schema))) stop('Unexpected destination: ',x)
  paste(p,collapse='.')
}
exists_table <- function(con,path) {
  p <- strsplit(path,'.',fixed=TRUE)[[1]]
  as.numeric(DBI::dbGetQuery(con,sprintf("SELECT COUNT(*) AS n FROM `%s.%s.INFORMATION_SCHEMA.TABLES` WHERE table_name='%s'",p[1],p[2],p[3]))$n[1])>0
}
run_sql <- function(con,cfg,name) {
  sql <- as.character(glue::glue_data(cfg,paste(readLines(file.path('queries',paste0(name,'.sql')),warn=FALSE),collapse='\n')))
  message('Executing ',name)
  DBI::dbExecute(con,sql)
  invisible(TRUE)
}
check_columns <- function(con,path,cols) {
  p <- strsplit(path,'.',fixed=TRUE)[[1]]
  actual <- DBI::dbGetQuery(con,sprintf("SELECT column_name FROM `%s.%s.INFORMATION_SCHEMA.COLUMNS` WHERE table_name='%s'",p[1],p[2],p[3]))$column_name
  missing <- setdiff(cols,actual)
  if(length(missing)) stop(path,': missing columns: ',paste(missing,collapse=', '))
}
preflight_g2 <- function(con,cfg) {
  p <- cfg$source_project
  check_columns(con,paste0(p,'.g2.account'),c('party_id','acct_id','open_dte','acct_typ_cde','porf_typ_cde','frst_rpt_dte','rsub_base_cde','rsub_sfx_cde','max_delq_amt','orgn_chrg_off_amt','high_past_due_amt','acct_cls_cde','ecoa_cde',if(cfg$g2_use_obs_date) 'obs_date'))
  check_columns(con,paste0(p,'.g2.acct_acty'),c('party_id','acct_id','payt_pttrn_txt','acct_rte_prfl_cde','curr_bal_amt','rte_rem_cde','gnrc_rem_cde','past_due_amt','payt_amt','high_cr_amt','cr_lmt_amt',if(cfg$g2_use_obs_date) 'obs_date'))
  check_columns(con,paste0(p,'.g2.data_condition_cleartext'),c('party_id','acct_id','supr_rsn_cde','strt_dte'))
  check_columns(con,paste0(p,'.common.scrattr_esyf03'),c('partyid','esyf03_score','obs_date'))
  check_columns(con,paste0(p,'.common.ref_reporting_subscriber'),c('rsubbasecde','rsubsfxcde','kindofbuscdeposn1','kindofbuscdeposn2','rsublongnme','rsubshrtnme'))
}
prepare_sampling_query <- function(cfg,index) {
  tiers <- c('Unscoreable','SubPrime','NearPrime','Prime','PrimePlus','SuperPrime')
  if(!all(c('trade_lob','cvtg03_tier','n') %in% names(index))) stop('Invalid sampling index')
  index <- index[index$trade_lob %in% cfg$trade_lobs, ,drop=FALSE]
  index$n <- as.numeric(index$n)
  if(!nrow(index) || anyNA(index$n) || any(!is.finite(index$n) | index$n<0) || sum(index$n)<=0 || anyNA(index$cvtg03_tier) || any(!index$cvtg03_tier %in% tiers) || anyDuplicated(index[c('trade_lob','cvtg03_tier')])) stop('Invalid strata/counts')
  if(length(cfg$sample_size)!=1 || !is.numeric(cfg$sample_size) || !is.finite(cfg$sample_size) || cfg$sample_size<1 || cfg$sample_size!=floor(cfg$sample_size)) stop('Invalid sample_size')
  index$pct <- index$n/sum(index$n)
  index$target_n <- floor(index$pct*cfg$sample_size)
  cfg$quota_sql <- paste(sprintf("SELECT '%s' AS trade_lob, '%s' AS cvtg03_tier, %.0f AS target_n",index$trade_lob,index$cvtg03_tier,index$target_n),collapse=' UNION ALL ')
  list(cfg=cfg,index=index)
}
update_table_index <- function(con,cfg) {
  path <- cfg$index_table
  DBI::dbExecute(con,sprintf('CREATE TABLE IF NOT EXISTS `%s` (rundate STRING, `user` STRING, start_date STRING, end_date STRING, table_name STRING, sample_size STRING, last_updt STRING)',path))
  vals <- c(format(Sys.Date()),Sys.info()[['user']],cfg$start_date,cfg$end_date,cfg$output_table_name,format(cfg$sample_size,scientific=FALSE,trim=TRUE),format(Sys.Date()))
  vals <- as.character(DBI::dbQuoteString(con,vals))
  cols <- 'rundate, `user`, start_date, end_date, table_name, sample_size, last_updt'
  DBI::dbExecute(con,sprintf('INSERT INTO `%s` (%s) SELECT %s EXCEPT DISTINCT SELECT %s FROM `%s`',path,cols,paste(vals,collapse=', '),cols,path))
}
