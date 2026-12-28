CREATE TABLE `{table_name}_oltdb_extract` AS
WITH personal AS (
 SELECT DISTINCT rqst_id,rqst_date,perm_id,file_src,fulfillment_id,obs_date
 FROM `{source_project}.oltdb.oltdb_personal_addr_cleartext`
 WHERE rqst_date BETWEEN DATE '{start_date}' AND DATE '{end_date}'
 AND obs_date BETWEEN DATE '{start_date}' AND DATE '{end_date}'
 AND file_src='RQST' AND fulfillment_id IN ('turf','ufo') AND perm_id IS NOT NULL AND prdt_cde='07000'
), eligible AS (
 SELECT isub_cde FROM `{source_project}.g2.credit_inq_1` WHERE EXTRACT(YEAR FROM inq_tsp)>=2022
 UNION DISTINCT SELECT isub_cde FROM `{source_project}.g2.credit_inq_2` WHERE EXTRACT(YEAR FROM inq_tsp)>=2022
 UNION DISTINCT SELECT isub_cde FROM `{source_project}.g2.credit_inq_3` WHERE EXTRACT(YEAR FROM inq_tsp)>=2022
 UNION DISTINCT SELECT isub_cde FROM `{source_project}.g2.credit_inq_4` WHERE EXTRACT(YEAR FROM inq_tsp)>=2022
), events AS (
 SELECT DISTINCT rqst_id,rqst_date,file_src,fulfillment_id,a.isub_cde,
 IFNULL(frst_nme,'') AS first_name, IFNULL(midl_nme,'') AS middle_name, IFNULL(last_nme,'') AS last_name,
 REGEXP_REPLACE(IFNULL(ssn_log_dsc,''),r'[^0-9]','') AS ssn,
 REGEXP_REPLACE(IFNULL(age_inp_dsc,''),r'[^0-9]','') AS dob,
 CASE WHEN LENGTH(addr_line1_txt)>3 THEN addr_line1_txt ELSE TRIM(REGEXP_REPLACE(CONCAT(IFNULL(addr_hse_num,''),' ',IFNULL(geog_dir_cde,''),' ',IFNULL(str_nme,''),' ',IFNULL(addr_str_typ_cde,''),' ',IFNULL(apt_num,'')),r' +',' ')) END AS street_address,
 city_nme,state_cde,TRIM(CONCAT(IFNULL(zip_cde,''),IFNULL(zip_extnd_cde,''))) AS zip,
 REGEXP_REPLACE(TRIM(CONCAT(IFNULL(phn_area_cde,''),IFNULL(phn_xchng_num,''),IFNULL(phn_sfx_num,''))),r'[^0-9]','') AS phone,obs_date
 FROM `{source_project}.oltdb.oltdb_event_input_cleartext` a JOIN eligible b ON a.isub_cde=b.isub_cde
 WHERE rqst_date BETWEEN DATE '{start_date}' AND DATE '{end_date}' AND obs_date BETWEEN DATE '{start_date}' AND DATE '{end_date}'
 AND file_src='RQST' AND fulfillment_id IN ('turf','ufo')
), subs AS (
 SELECT inq_sub_cde AS isub_cde,TRIM(sub_lng_nme) AS isub_long_name
 FROM `{source_project}.common.inquiry_subcode`
 WHERE TRIM(sub_lng_nme) NOT IN ('TRANSUNION INTERACTIVE','KARMATUITEST','TRANSUNION','') AND inq_sub_cde!='A3148130' AND TRIM(sub_lng_nme) NOT LIKE '%TRANSUNION%'
 QUALIFY ROW_NUMBER() OVER(PARTITION BY inq_sub_cde ORDER BY upd_tsp DESC)=1
), initial AS (
 SELECT DISTINCT p.rqst_id,p.rqst_date,p.perm_id,e.isub_cde,s.isub_long_name,e.first_name,e.middle_name,e.last_name,e.ssn,e.dob,e.phone,e.street_address,e.city_nme,e.state_cde,e.zip
 FROM personal p JOIN events e USING(rqst_id,rqst_date,file_src,fulfillment_id,obs_date) JOIN subs s ON e.isub_cde=s.isub_cde
 WHERE LENGTH(street_address)>0 AND LENGTH(zip)>=5 AND state_cde!='PR' AND LENGTH(phone)>8 AND LENGTH(ssn)=9 AND LENGTH(dob)=8 AND LENGTH(CONCAT(first_name,last_name))>=2
)
SELECT * FROM initial
QUALIFY rqst_id IS NOT NULL AND COUNT(*) OVER(PARTITION BY rqst_id)=1 AND COUNT(*) OVER(PARTITION BY rqst_date,perm_id)=1;
