CREATE TABLE `{table_name}_inq_g2_mrgd` AS
WITH initial AS (
 SELECT DISTINCT i.*,a.*,ABS(DATE_DIFF(a.open_dte,i.rqst_date,DAY)) AS date_delta
 FROM `{table_name}_oltdb_extract` i JOIN `{table_name}_g2_extract` a
 ON `{source_project}.common.Perm2Party`(i.perm_id)=a.party_id AND i.rqst_date=a.open_dte
 JOIN `{inquiry2subscriber_table_name}` m ON i.isub_cde=m.isub_cde AND a.rsub_base_cde=m.rsub_base_cde AND a.rsub_sfx_cde=m.rsub_sfx_cde
), closest AS (
 SELECT * FROM initial QUALIFY date_delta=MIN(date_delta) OVER(PARTITION BY rqst_id)
), unique_request AS (
 SELECT * FROM closest WHERE rqst_id IS NOT NULL QUALIFY COUNT(*) OVER(PARTITION BY rqst_id)=1
)
SELECT * FROM unique_request WHERE acct_id IS NOT NULL QUALIFY COUNT(*) OVER(PARTITION BY acct_id)=1;
