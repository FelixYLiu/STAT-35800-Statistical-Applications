# Export a compact provenance inventory. Full byte verification is optional on
# ordinary reruns; use run_project.R --offline --verify-sources to recompute it.
metadata_files <- list.files("data/raw", pattern = "[.]source[.]json$", recursive = TRUE, full.names = TRUE)
check(length(metadata_files) > 700L, "The raw source inventory is incomplete.")
verify_bytes <- "--verify-sources" %in% commandArgs(trailingOnly = TRUE)
sources <- rbindlist(lapply(metadata_files, function(path) {
  info <- jsonlite::fromJSON(path)
  source_path <- info$file
  check(file.exists(source_path), paste("Missing cached source:", source_path))
  # file.access() reports false negatives for some OneDrive files in this R
  # session. Hash an actual binary read rather than relying on that preflight.
  hash_ok <- if (verify_bytes) identical(digest::digest(
    readBin(source_path, what = "raw", n = file.info(source_path)$size),
    serialize = FALSE, algo = "sha256"), info$sha256) else NA
  if (verify_bytes) check(hash_ok, paste("Raw source checksum changed:", source_path))
  data.table(file = source_path, canonical_url = info$canonical_url %||% info$url,
             retrieval_url = info$retrieval_url %||% info$url,
             kind = info$kind %||% "complete_source", bytes = file.info(source_path)$size,
             sha256 = info$sha256,
             remote_full_sha256 = info$remote_full_sha256 %||% "",
             checksum_verified = hash_ok)
}), fill = TRUE)
setorder(sources, file)
fwrite(sources, "sources.csv", na = "")
if (verify_bytes) write_audit(sources[, .(file, checksum_verified)], "source_hash_validation")
cat("Exported", nrow(sources), "source records; full checksum verification:", verify_bytes, "\n")
