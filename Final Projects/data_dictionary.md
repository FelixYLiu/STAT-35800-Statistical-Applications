# County-election analysis data

One row in `data/processed/county_panel.csv` is one county in one presidential election. The primary sample contains four observed elections for each included county. `county_elections_all.csv` retains county-election rows outside the primary sample and their explicit exclusion reasons.

| Field | Definition |
| --- | --- |
| `county_fips` | Five-character Census county identifier; leading zeros retained; Shannon/Oglala Lakota harmonized to 46102 |
| `state_po`, `state` | Postal abbreviation; `state` is a model grouping factor |
| `year_num`, `year` | Election year; `year` is the model's categorical election indicator |
| `acs_year` | ACS five-year release ending two years before the election |
| `unemployment_year` | Calendar year immediately before the election |
| `cycle` | Elapsed presidential cycles since 2012: 0, 1, 2, 3 |
| `state_year` | Unique state-election grouping factor |
| `dem_votes`, `rep_votes` | Observed candidate totals after voting-mode reconciliation |
| `two_party_votes` | Democratic plus Republican votes |
| `reported_total` | Provider's reported all-candidate county total; never summed across candidate rows |
| `share_dem` | `dem_votes / two_party_votes` |
| `vote_logit` | `log((dem_votes + 0.5) / (rep_votes + 0.5))`; continuity adjustment only in transformation |
| `population` | ACS B01001 total resident population |
| `adult_population` | B01001 male cells 007-025 plus female cells 031-049, residents 18+ |
| `college` | B15002 cells 015-018 and 032-035 divided by cell 001; bachelor's or higher among residents 25+ |
| `senior` | B01001 cells 020-025 and 044-049 divided by adult population; residents 65+ among residents 18+ |
| `white` | B03002 cell 003 / cell 001; non-Hispanic White alone |
| `black` | B03002 cell 004 / cell 001; non-Hispanic Black alone |
| `asian` | B03002 cell 006 / cell 001; non-Hispanic Asian alone |
| `hispanic` | B03002 cell 012 / cell 001; Hispanic of any race |
| `other` | Remaining non-Hispanic categories; `1 - white - black - asian - hispanic` |
| `income_nominal` | ACS B19013 cell 001, in that release's dollar-year units |
| `income_2022` | Income rescaled using the retrieved annual US CPI index, to 2022 dollars |
| `income` | `log2(income_2022)` |
| `unemployment` | Prior-year county unemployment rate, in percentage points, from USDA/BLS |
| `rucc_2003` | USDA's observed 2003 Rural-Urban Continuum Code |
| `nonmetro` | One for RUCC 4-9, zero for RUCC 1-3; fixed baseline classification |
| `primary`, `exclusion_reason` | Inclusion indicator and explicit sample decision |

For every changing covariate, `_B` is its county mean minus the equally weighted mean of county means, divided by its analysis unit. `_W` is the observed value minus that county's mean, divided by the same unit. Demographic proportion units are 0.10, income units are one log2 unit (a doubling), and unemployment units are one percentage point. Non-Hispanic White share is omitted from regression to avoid compositional collinearity. No racial share measures actual voter composition.

The raw ACS cells retain `E` estimates and `M` margins of error. Negative sentinel values, nonnumeric annotations, and unavailable estimates are treated as missing; no values are invented. Derived proportions use their stated denominators, not the number of votes. Model-based intervals in the draft do not propagate ACS measurement error.

`output/audit/nc_2024_official_validation.csv` checks both major-party totals in all 100 NC counties against the original official NCSBE results, resolving the unlabeled component rows in MEDSL. Unused duplicate components in South Carolina are retained in the input audit while TOTAL rows supply the outcome.

The Missouri Kansas City election-authority unit covers the Kansas City portion of Jackson County. Its observed totals are combined with those of the outside-city Jackson County authority, after selecting modes within each reporting unit. Both are then matched to Census county 29095. The original unit labels and source FIPS values remain in `output/audit/missouri_reporting_geography.csv`; all-candidate totals are counted once per authority before aggregation.
