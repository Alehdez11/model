CREATE TABLE `{table_name}_g2_extract` AS
WITH acct AS (
 SELECT DISTINCT acct_id,party_id,acct_typ_cde,porf_typ_cde,frst_rpt_dte,open_dte,rsub_base_cde,rsub_sfx_cde,max_delq_amt,orgn_chrg_off_amt,high_past_due_amt,
 DATE_SUB(DATE_TRUNC(CASE WHEN DATE_ADD(open_dte,INTERVAL 31 DAY)>=CURRENT_DATE() THEN open_dte ELSE DATE_ADD(open_dte,INTERVAL 31 DAY) END,MONTH),INTERVAL 1 DAY) AS eom_mrg_dte{g2_date_select}
 FROM `{source_project}.g2.account`
 WHERE acct_cls_cde=1 AND ecoa_cde='I' AND open_dte BETWEEN DATE '{start_date}' AND DATE '{end_date}'
), actv AS (
 SELECT DISTINCT party_id,acct_id,payt_pttrn_txt,acct_rte_prfl_cde,curr_bal_amt,rte_rem_cde,gnrc_rem_cde,past_due_amt,payt_amt,high_cr_amt,cr_lmt_amt{g2_date_select}
 FROM `{source_project}.g2.acct_acty`
), ref AS (
 SELECT DISTINCT rsubbasecde AS rsub_base_cde,rsubsfxcde AS rsub_sfx_cde,kindofbuscdeposn1 AS k1,kindofbuscdeposn2 AS k2,TRIM(rsublongnme) AS rsub_long_name,TRIM(rsubshrtnme) AS rsub_short_name
 FROM `{source_project}.common.ref_reporting_subscriber`
), cond0 AS (
 SELECT party_id,acct_id,supr_rsn_cde,IF(supr_rsn_cde IN (6,14,15,19,24,25,26),1,0) AS supr_rsn_frd,MIN(strt_dte) AS supr_cde_strt_dte
 FROM `{source_project}.g2.data_condition_cleartext` WHERE acct_id IS NOT NULL AND party_id IS NOT NULL AND supr_rsn_cde IS NOT NULL GROUP BY 1,2,3,4
), cond AS (
 SELECT party_id,acct_id,MIN(IF(supr_rsn_frd=1,supr_cde_strt_dte,NULL)) AS supr_rsn_frd_strt_dte,MAX(supr_rsn_frd) AS supr_rsn_frd,STRING_AGG(CAST(supr_rsn_cde AS STRING),'|' ORDER BY supr_rsn_cde) AS supr_rsn_cdes FROM cond0 GROUP BY 1,2
), score0 AS (
 SELECT SAFE_CAST(partyid AS INT64) AS party_id,SAFE_CAST(TRIM(esyf03_score) AS INT64) AS cvtg03,obs_date
 FROM `{source_project}.common.scrattr_esyf03` WHERE obs_date>=DATE '{start_date}'
), score AS (
 SELECT DISTINCT party_id,cvtg03,obs_date,CASE WHEN cvtg03<=300 THEN 'Unscoreable' WHEN cvtg03<=600 THEN 'SubPrime' WHEN cvtg03<=660 THEN 'NearPrime' WHEN cvtg03<=720 THEN 'Prime' WHEN cvtg03<=780 THEN 'PrimePlus' WHEN cvtg03>780 THEN 'SuperPrime' ELSE 'Unscoreable' END AS cvtg03_tier FROM score0
), base AS (
 SELECT DISTINCT a.acct_id,a.party_id,a.open_dte,a.rsub_base_cde,a.rsub_sfx_cde,r.rsub_long_name,
 IFNULL(a.orgn_chrg_off_amt,0) AS orgn_chrg_off_amt,IFNULL(a.high_past_due_amt,0) AS high_past_due_amt,IFNULL(a.max_delq_amt,0) AS max_delq_amt,
 IFNULL(v.high_cr_amt,0) AS high_cr_amt,IFNULL(v.cr_lmt_amt,0) AS cr_lmt_amt,IFNULL(v.past_due_amt,0) AS past_due_amt,IFNULL(v.payt_amt,0) AS payt_amt,IFNULL(v.curr_bal_amt,0) AS curr_bal_amt,
 COALESCE(REVERSE(CONCAT(v.acct_rte_prfl_cde,TRIM(v.payt_pttrn_txt))),'1') AS payt_pttrn_txt,
 IF(REGEXP_CONTAINS(COALESCE(SUBSTR(REVERSE(CONCAT(v.acct_rte_prfl_cde,TRIM(v.payt_pttrn_txt))),1,12),'11'),r'[GHJKL]'),1,0) AS coin12,
 IF(REGEXP_CONTAINS(COALESCE(SUBSTR(REVERSE(CONCAT(v.acct_rte_prfl_cde,TRIM(v.payt_pttrn_txt))),1,6),'11'),r'[345GHJKL]'),1,0) AS dpd60plusin6,
 IFNULL(d.supr_rsn_frd,0) AS supr_rsn_frd,d.supr_rsn_frd_strt_dte,d.supr_rsn_cdes,s.cvtg03,IFNULL(s.cvtg03_tier,'Unscoreable') AS cvtg03_tier,
 CASE WHEN a.acct_typ_cde IN ('AL','AU') OR (a.acct_typ_cde='LE' AND a.porf_typ_cde='I' AND ((r.k1='A' AND r.k2 IN ('A','C','L','N','U','Z')) OR (r.k1 IN ('B','F','Q','Z') AND r.k2='A'))) THEN 1 ELSE 0 END AS lob_auto,
 IF(r.k1 IN ('B','F','N','Q') AND a.porf_typ_cde IN ('R','O','C') AND a.acct_typ_cde IN ('BC','CB','CC','SC','FX'),1,0) AS lob_card,
 CASE WHEN a.porf_typ_cde NOT IN ('R','O','C') THEN 0 WHEN r.k1 IN ('C','D','G','H','J','L','T') OR (r.k1='A' AND r.k2 IN ('P','R','T')) OR (r.k1='S' AND r.k2 IN ('G','Z')) OR a.acct_typ_cde IN ('HG','CH') THEN 1 ELSE 0 END AS lob_retail,
 IF(a.porf_typ_cde='I' AND r.k1!='E' AND a.acct_typ_cde IN ('US','NT','CO'),1,0) AS lob_unsecured,
 IF(a.porf_typ_cde='I' AND a.acct_typ_cde IN ('AX','CI','GS','HG','IS','MB','PS','RD','SE','SH','SO','TS'),1,0) AS lob_secured,
 IF(v.gnrc_rem_cde IN ('NIR','SLP') OR v.rte_rem_cde='SGL' OR a.acct_typ_cde='ST' OR (r.k1='E' AND a.acct_typ_cde='NT'),1,0) AS lob_student,
 IF((a.porf_typ_cde='M' OR a.acct_typ_cde IN ('CV','CY','FL','FR','RE','RM','VM')) AND a.acct_typ_cde NOT IN ('FI','HE','HI','RL','SI','SM'),1,0) AS lob_mortgage
 FROM acct a JOIN actv v ON a.party_id=v.party_id AND a.acct_id=v.acct_id
 {g2_date_join}
 JOIN ref r ON a.rsub_base_cde=r.rsub_base_cde AND a.rsub_sfx_cde=r.rsub_sfx_cde
 LEFT JOIN cond d ON a.party_id=d.party_id AND a.acct_id=d.acct_id
 LEFT JOIN score s ON a.party_id=s.party_id AND a.eom_mrg_dte=s.obs_date
), classified AS (
 SELECT DISTINCT * EXCEPT(lob_auto,lob_card,lob_retail,lob_unsecured,lob_secured,lob_student,lob_mortgage),
 CASE WHEN lob_auto=1 THEN 'AUTO' WHEN lob_card=1 THEN 'CARD' WHEN lob_retail=1 THEN 'RETAIL' WHEN lob_unsecured=1 THEN 'UNSECURED' WHEN lob_student=1 THEN 'STUDENT' WHEN lob_secured=1 THEN 'SECURED' WHEN lob_mortgage=1 THEN 'MORTGAGE' ELSE 'OTHER' END AS trade_lob FROM base
)
SELECT * FROM classified WHERE trade_lob IN ({lobs_});
