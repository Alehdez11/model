# Optional: reconstruct the reference RDS from the supplied screenshot, NOT a new G2 run.
# Run in RStudio only if the actual original RDS is unavailable.
recreate_legacy_index <- function(path='stratified_sampling_index.rds') {
  if(file.exists(path)) stop('Refusing to overwrite existing RDS')
  lobs <- c('AUTO','RETAIL','CARD','SECURED','UNSECURED')
  tiers <- c('Unscoreable','SubPrime','NearPrime','Prime','PrimePlus','SuperPrime')
  n <- c(1302281,11042820,14308157,17612618,20645419,16167391,
         953845,17826735,36895970,35213836,30101476,30696214,
         9334532,48925462,59170152,63867650,59781351,52622045,
         842419,14221798,9868135,5634068,3941938,2209800,
         720123,23452502,21598238,13651829,9166598,3997423)
  data <- data.frame(trade_lob=factor(rep(lobs,each=6),levels=lobs),cvtg03_tier=factor(rep(tiers,5),levels=tiers),n=n,pct=n/sum(n))
  saveRDS(data,path)
  print(data)
  invisible(data)
}
