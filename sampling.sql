CREATE TABLE `{output_table_name}` AS
WITH quotas AS ({quota_sql}), ranked AS (
 SELECT m.*,q.target_n,ROW_NUMBER() OVER(PARTITION BY m.trade_lob,m.cvtg03_tier ORDER BY RAND()) AS sample_rank
 FROM `{table_name}_inq_g2_mrgd` m JOIN quotas q USING(trade_lob,cvtg03_tier)
)
SELECT DISTINCT * FROM (
 SELECT * EXCEPT(target_n,sample_rank) FROM ranked WHERE sample_rank<=target_n
 UNION ALL SELECT * FROM `{table_name}_inq_g2_mrgd` WHERE supr_rsn_frd>0
);
