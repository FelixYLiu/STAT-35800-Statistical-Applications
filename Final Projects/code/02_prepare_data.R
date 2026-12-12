# Reconstruct the county-election panel from saved, observed source cells.
# Run from Final Projects, after code/01_download_data.py has completed.
source("code/00_setup.R")

normalize_fips <- function(x) {
  value <- trimws(as.character(x))
  valid <- grepl("^[0-9]+$", value)
  value[valid] <- sprintf("%05d", as.integer(value[valid]))
  value[!valid] <- NA_character_
  value[value == "46113"] <- "46102"  # Shannon -> Oglala Lakota; unchanged county.
  value
}

allowed_states <- setdiff(state.abb, c("AK", "HI", "CT"))
raw <- fread("data/raw/elections/countypres_2000-2024.csv", colClasses = "character")
raw[, `:=`(year = as.integer(year), candidatevotes = as.numeric(candidatevotes),
           totalvotes = as.numeric(totalvotes), county_fips_original = county_fips)]
raw <- raw[year %in% study_years]
raw[, county_fips := normalize_fips(county_fips)]
raw[, reporting_unit := paste(state_po, county_name, county_fips_original, sep = "|")]
# The KCEB reporting unit is the Kansas City portion of Jackson County, not a
# separate Census county. Its source FIPS is invalid as a county identifier.
# Combine its observed totals with the outside-city Jackson election authority.
raw[state_po == "MO" & county_name == "KANSAS CITY", county_fips := "29095"]
write_audit(unique(raw[state_po == "MO" & county_name %chin% c("KANSAS CITY", "JACKSON"),
  .(year, county_name, county_fips_original, county_fips, reporting_unit)]), "missouri_reporting_geography")
raw[, mode := toupper(trimws(fifelse(is.na(mode) | mode == "", "UNSPECIFIED", mode)))]
write_audit(raw[, .N, by = .(year, state_po, mode)], "election_mode_inventory")
write_audit(raw[is.na(county_fips)], "election_missing_fips")
major <- raw[party %chin% c("DEMOCRAT", "REPUBLICAN") & !is.na(county_fips)]
check(all(is.finite(major$candidatevotes) & major$candidatevotes >= 0), "Invalid major-party vote count.")
duplicates <- major[, .N, by = .(year, state_po, county_fips, reporting_unit, party, candidate, mode)][N > 1]
write_audit(duplicates, "election_duplicate_keys")
major[, selected := if (any(mode == "TOTAL")) mode == "TOTAL" else TRUE,
      by = .(year, state_po, county_fips, reporting_unit, party)]
selected_duplicates <- major[selected == TRUE,
  .N, by = .(year, state_po, county_fips, reporting_unit, party, candidate, mode)][N > 1]
# NC's 2024 four voting components lost their mode labels in MEDSL. Validate
# their sums against the official NCSBE results before allowing this exception.
check(nrow(selected_duplicates[!(year == 2024L & state_po == "NC" & mode == "UNSPECIFIED")]) == 0,
      "Unresolved repeated selected candidate/mode rows require review.")
nc_internal <- raw[year == 2024L & state_po == "NC",
  .(sum_candidate_rows = sum(candidatevotes), reported = first(totalvotes)), by = county_fips]
check(nrow(nc_internal) == 100 && all(nc_internal$sum_candidate_rows == nc_internal$reported),
      "NC unlabeled components do not reproduce all county vote totals.")
nc_zip <- "data/raw/elections/nc_official_2024_precinct.zip"
check(file.exists(nc_zip), "The NC official validation file is required.")
nc_member <- unzip(nc_zip, list = TRUE)$Name[1]
nc_official <- as.data.table(read.delim(unz(nc_zip, nc_member), check.names = FALSE,
                                      quote = "", stringsAsFactors = FALSE))
nc_official <- nc_official[`Contest Name` == "US PRESIDENT" & `Choice Party` %chin% c("DEM", "REP"),
  .(official_votes = sum(`Total Votes`)), by = .(county_name = County, party_code = `Choice Party`)]
nc_medsl <- major[year == 2024L & state_po == "NC", .(medsl_votes = sum(candidatevotes)),
                  by = .(county_name, party)]
nc_medsl[, party_code := fifelse(party == "DEMOCRAT", "DEM", "REP")]
nc_check <- merge(nc_official, nc_medsl, by = c("county_name", "party_code"), all = TRUE)
nc_check[, difference := medsl_votes - official_votes]
write_audit(nc_check, "nc_2024_official_validation")
check(nrow(nc_check) == 200L && all(is.finite(nc_check$difference) & nc_check$difference == 0),
      "MEDSL NC components disagree with official county presidential results.")

# TOTAL supersedes component modes for that county/party. When TOTAL is absent,
# sum component rows. Unlabeled NC components are independently validated above.
party_votes <- major[, {
  total_rows <- mode == "TOTAL"
  keep <- if (any(total_rows)) total_rows else rep(TRUE, .N)
  .(votes = sum(candidatevotes[keep]),
    selection = if (any(total_rows)) "TOTAL" else "sum components (NC blanks independently validated)",
    selected_rows = sum(keep), candidate_names = paste(unique(candidate[keep]), collapse = "; "),
    component_votes = if (any(total_rows) && any(!total_rows)) sum(candidatevotes[!total_rows]) else NA_real_)
}, by = .(year, state_po, county_fips, reporting_unit, party)]
write_audit(party_votes, "election_party_aggregation")
check(nrow(party_votes[, .N, by = .(year, state_po, county_fips, reporting_unit, party)][N != 1]) == 0,
      "Reporting-unit/party totals are not unique.")
votes <- dcast(party_votes, year + state_po + county_fips ~ party, value.var = "votes",
               fun.aggregate = sum, fill = NA_real_)
setnames(votes, c("DEMOCRAT", "REPUBLICAN"), c("dem_votes", "rep_votes"))
unit_info <- raw[!is.na(county_fips), .(
  county_name = first(county_name), reported_total = max(totalvotes, na.rm = TRUE),
  n_reported_totals = uniqueN(totalvotes), version = paste(sort(unique(version)), collapse = ";")),
  by = .(year, state_po, county_fips, reporting_unit)]
county_info <- unit_info[, .(
  county_name = if (state_po[1] == "MO" && county_fips[1] == "29095") "JACKSON" else first(county_name),
  reported_total = sum(reported_total), n_reported_totals = max(n_reported_totals),
  version = paste(sort(unique(version)), collapse = ";")), by = .(year, state_po, county_fips)]
votes <- merge(votes, county_info, by = c("year", "state_po", "county_fips"), all.x = TRUE)
votes[, two_party_votes := dem_votes + rep_votes]
votes[, vote_integrity := is.finite(dem_votes) & is.finite(rep_votes) &
        dem_votes >= 0 & rep_votes >= 0 & two_party_votes > 0 & two_party_votes <= reported_total]
write_audit(votes[!vote_integrity | n_reported_totals != 1], "election_total_exceptions")
write_audit(votes[, .(dem_votes = sum(dem_votes), rep_votes = sum(rep_votes),
                     reported_total = sum(reported_total)), by = .(year, state_po)], "state_vote_totals")

# Exact ACS estimates/MOEs from sequence-format releases.
old_files <- list.files("data/raw/acs", pattern = "^county_cells[.]csv$", recursive = TRUE, full.names = TRUE)
check(length(old_files) == 47L * 3L, "ACS 2010/2014/2018 downloads are incomplete; rerun the downloader.")
old_acs <- rbindlist(lapply(old_files, fread, colClasses = "character"), fill = TRUE)
check(all(c(2010L, 2014L, 2018L) %in% as.integer(old_acs$acs_year)), "An early ACS wave is missing.")

# Exact county rows of the 2022 table-based files; preserve all E/M fields.
tables <- c("B01001", "B03002", "B15002", "B19013")
new_tables <- lapply(tables, function(table) {
  path <- file.path("data/raw/acs/2022", paste0(table, "_counties.dat"))
  check(file.exists(path), paste("Missing official ACS county extract:", table))
  tab <- fread(path, sep = "|", colClasses = "character", na.strings = c("", "null"))
  check("GEO_ID" %in% names(tab), "2022 geography field changed.")
  setnames(tab, names(tab), sub("^([^_]+)_([EM])([0-9]{3})$", "\\1_\\3\\2", names(tab)))
  tab[, county_fips := substring(GEO_ID, nchar(GEO_ID) - 4L)]
  tab[, GEO_ID := NULL]
  check(!anyDuplicated(tab$county_fips), "Duplicate ACS 2022 counties.")
  tab
})
new_acs <- Reduce(function(a, b) merge(a, b, by = "county_fips", all = TRUE), new_tables)
new_acs[, acs_year := "2022"]
acs <- rbindlist(list(old_acs, new_acs), fill = TRUE)
acs[, `:=`(county_fips = normalize_fips(county_fips), acs_year = as.integer(acs_year))]
check(!anyDuplicated(acs[, .(county_fips, acs_year)]), "Repeated ACS county-year.")
cell_columns <- grep("_[0-9]{3}[EM]$", names(acs), value = TRUE)
for (column in cell_columns) {
  values <- suppressWarnings(as.numeric(acs[[column]]))
  # ACS annotations and negative sentinel codes are missing values, not counts.
  values[!is.finite(values) | values < 0] <- NA_real_
  set(acs, j = column, value = values)
}
cell <- function(table, number) acs[[sprintf("%s_%03dE", table, number)]]
sum_cells <- function(table, numbers) Reduce(`+`, lapply(numbers, function(n) cell(table, n)))
acs[, population := cell("B01001", 1)]
acs[, adult_population := sum_cells("B01001", c(7:25, 31:49))]
acs[, senior_count := sum_cells("B01001", c(20:25, 44:49))]
acs[, college_count := sum_cells("B15002", c(15:18, 32:35))]
acs[, education_population := cell("B15002", 1)]
acs[, race_population := cell("B03002", 1)]
acs[, `:=`(college = college_count / education_population,
           senior = senior_count / adult_population,
           black = cell("B03002", 4) / race_population,
           hispanic = cell("B03002", 12) / race_population,
           asian = cell("B03002", 6) / race_population,
           white = cell("B03002", 3) / race_population,
           income_nominal = cell("B19013", 1))]
acs[, other := 1 - white - black - hispanic - asian]
acs[abs(other) < 1e-12, other := 0]

cpi_data <- as.data.table(jsonlite::fromJSON("data/raw/economy/us_cpi_2010_2022.json")[[2]])
cpi <- cpi_data[, .(acs_year = as.integer(date), cpi = value)]
check(all(acs_years %in% cpi$acs_year), "CPI year missing.")
check(all(is.finite(cpi$cpi) & cpi$cpi > 0), "Invalid CPI index.")
reference_cpi <- cpi[acs_year == 2022L, cpi]
acs <- merge(acs, cpi, by = "acs_year", all.x = TRUE)
acs[, income_2022 := income_nominal * reference_cpi / cpi]
acs[, income := log2(income_2022)]
write_audit(cpi, "income_inflation_index")

unemp_raw <- as.data.table(readxl::read_excel("data/raw/usda/unemployment_2000_2023.xlsx", skip = 4))
unemp_raw[, county_fips := normalize_fips(FIPS_Code)]
unemp_columns <- paste0("Unemployment_rate_", unemployment_years)
check(all(unemp_columns %in% names(unemp_raw)), "USDA unemployment columns changed.")
unemp <- melt(unemp_raw, id.vars = "county_fips", measure.vars = unemp_columns,
              variable.name = "variable", value.name = "unemployment")
unemp[, unemployment_year := as.integer(sub("Unemployment_rate_", "", variable))]
unemp[, unemployment := as.numeric(unemployment)]
unemp <- unemp[, .(county_fips, unemployment_year, unemployment)]
check(!anyDuplicated(unemp[, .(county_fips, unemployment_year)]), "Repeated unemployment keys.")
rucc <- as.data.table(readxl::read_excel("data/raw/usda/rucc_2003.xls"))
rucc <- rucc[, .(county_fips = normalize_fips(`FIPS Code`),
                 rucc_2003 = as.integer(`2003 Rural-urban Continuum Code`))]
check(!anyDuplicated(rucc$county_fips), "Repeated RUCC county keys.")
rucc[, nonmetro := as.integer(rucc_2003 >= 4)]

timing <- data.table(year = study_years, acs_year = acs_years, unemployment_year = unemployment_years)
master <- merge(votes, timing, by = "year", all.x = TRUE)
analysis_columns <- c("county_fips", "acs_year", "population", "adult_population", "college", "senior",
                      "black", "hispanic", "asian", "white", "other", "income", "income_nominal", "income_2022")
master <- merge(master, acs[, ..analysis_columns], by = c("county_fips", "acs_year"), all.x = TRUE)
master <- merge(master, unemp, by = c("county_fips", "unemployment_year"), all.x = TRUE)
master <- merge(master, rucc, by = "county_fips", all.x = TRUE)
check(!anyDuplicated(master[, .(county_fips, year)]), "Join multiplied county-election observations.")

covariates <- c("college", "black", "hispanic", "asian", "other", "senior", "income", "unemployment", "nonmetro")
master[, complete_covariates := complete.cases(.SD) & apply(.SD, 1, function(x) all(is.finite(x))), .SDcols = covariates]
master[, proportion_integrity := apply(.SD, 1, function(x) all(is.finite(x) & x >= -1e-10 & x <= 1 + 1e-10)),
       .SDcols = c("college", "black", "hispanic", "asian", "white", "other", "senior")]
master[, exclusion_reason := fcase(
  !state_po %chin% allowed_states, "Outside primary geographic scope (AK/HI/DC/CT or other)",
  county_fips %chin% c("51019", "51515"), "Bedford county/city boundary change",
  !vote_integrity, "Invalid or missing vote totals",
  !complete_covariates, "Missing or unusable observed covariate",
  !proportion_integrity, "Invalid demographic proportion",
  default = "Eligible")]
master[, eligible_waves := sum(exclusion_reason == "Eligible"), by = county_fips]
master[exclusion_reason == "Eligible" & eligible_waves != 4L, exclusion_reason := "Incomplete four-election panel"]
master[, primary := exclusion_reason == "Eligible"]
write_audit(master[, .N, by = .(year, exclusion_reason)][order(year, exclusion_reason)], "sample_flow")
write_audit(master[primary == FALSE], "excluded_county_elections")
write_audit(master[state_po %chin% allowed_states & !complete_covariates,
                   c("county_fips", "county_name", "state_po", "year", covariates), with = FALSE], "missing_covariates")

panel <- copy(master[primary == TRUE])
check(nrow(panel) > 10000L, "Primary sample is unexpectedly small; inspect source coverage.")
check(all(panel[, .N, by = county_fips]$N == 4L), "Primary panel is not balanced.")
check(all(panel$year - panel$acs_year == 2L), "Demographic timing is incorrect.")
check(all(panel$year - panel$unemployment_year == 1L), "Economic timing is incorrect.")
state_keys <- unique(unemp_raw[State %chin% allowed_states & grepl("000$", county_fips),
  .(state_po = State, state_fips = substr(county_fips, 1, 2))])
check(all(substr(panel$county_fips, 1, 2) == state_keys$state_fips[match(panel$state_po, state_keys$state_po)]),
      "A county FIPS is inconsistent with its state.")
check(all(abs(panel$white + panel$black + panel$hispanic + panel$asian + panel$other - 1) < 1e-8),
      "Race/ethnicity proportions do not add to one.")
panel[, `:=`(share_dem = dem_votes / two_party_votes,
             vote_logit = log((dem_votes + 0.5) / (rep_votes + 0.5)),
             cycle = (year - 2012L) / 4,
             county_label = paste(county_name, state_po, sep = ", "))]
panel[, endpoint_adjustment_needed := dem_votes == 0 | rep_votes == 0]

changing <- c("college", "black", "hispanic", "asian", "other", "senior", "income", "unemployment")
units <- setNames(c(rep(0.1, 6), 1, 1), changing)
centers <- numeric(length(changing)); names(centers) <- changing
for (variable in changing) {
  county_mean <- panel[, .(average = mean(get(variable))), by = county_fips]
  centers[variable] <- mean(county_mean$average)
  b <- county_mean$average[match(panel$county_fips, county_mean$county_fips)]
  panel[, (paste0(variable, "_B")) := (b - centers[variable]) / units[variable]]
  panel[, (paste0(variable, "_W")) := (get(variable) - b) / units[variable]]
  check(max(abs(panel[, mean(get(paste0(variable, "_W"))), by = county_fips]$V1)) < 1e-8,
        paste("Within-county centering failed:", variable))
}
setorder(panel, state_po, county_fips, year)
panel[, `:=`(state = factor(state_po), county_fips = factor(county_fips),
             state_year = factor(paste(state_po, year, sep = "_")),
             year_num = year, year = factor(year, levels = study_years))]
master[, primary := county_fips %chin% as.character(unique(panel$county_fips)) & primary]

fwrite(master, "data/processed/county_elections_all.csv", na = "")
fwrite(panel, "data/processed/county_panel.csv", na = "")
saveRDS(list(panel = as.data.frame(panel), centers = centers, units = units,
             timing = timing, sample_flow = master[, .N, by = .(year, exclusion_reason)],
             prepared_utc = format(Sys.time(), tz = "UTC", usetz = TRUE)),
        "data/processed/county_panel.rds")
write_audit(panel[, .(counties = uniqueN(county_fips), observations = .N,
                     mean_share = mean(share_dem), median_share = median(share_dem),
                     min_votes = min(two_party_votes), max_votes = max(two_party_votes)), by = year], "dataset_summary")
write_audit(panel[, lapply(.SD, sd), by = county_fips, .SDcols = changing][,
              lapply(.SD, function(x) c(median = median(x), p10 = quantile(x, .1))), .SDcols = changing],
            "within_county_variation")
write_audit(data.table(check = c("unique county-election", "four observed elections per county", "correct ACS lag",
                                "correct unemployment lag", "race composition sums to one", "within centering"),
                       passed = TRUE), "structural_checks")
writeLines(capture.output(sessionInfo()), "output/logs/preparation_sessionInfo.txt")
cat("Prepared", nrow(panel), "observations from", uniqueN(panel$county_fips), "counties and",
    uniqueN(panel$state), "states. All plots and models are in code/analysis.Rmd.\n")
