# County partisan realignment: STAT 35800 final project

The active project studies demographic composition, local economic conditions, and presidential vote-share changes across 2012, 2016, 2020, and 2024.

**Edit [code/analysis.Rmd](code/analysis.Rmd) for all plots, model formulas, tables, and report text.** Its structure follows the earlier assignments: introduction and EDA, primary model equations and comparisons, effect interpretation, secondary racial-composition analysis, fitted plots, diagnostics, and discussion. The report ends with its sources. You can knit it to PDF in RStudio after preparing the inputs. The runner renders PDF and HTML into `output/`.

The edited draft is available as a [PDF report](output/analysis.pdf) or [HTML report](output/analysis.html). It contains 12,384 observations from 3,096 counties across four elections, nine figures, the M0-M5 primary sequence, and M6 introduced in the secondary analysis. The Figure 5 profiles and confidence bands are derived in the text. Model convergence is distinguished from the distributional limitations visible in the residual Q-Q plot. Validation records are in `output/audit/`.

The introduction gives the main fitted vote-share contrast on page 1. The outcome definition, Figure 1, and Tables 2 and 3 share page 2. Figures 2 and 3 and their commentary share page 3. Mixed-Effects Models begins on page 4, and Figure 4 shares a page with its coefficient table. The six primary specifications are introduced in plain language before model labels are assigned. The report gives the between/within vectors in their reporting units and states the random-effects and error distributions as equations. Tables 4 and 7 give maximized log-likelihoods, AIC, and BIC. Each is followed by a comparison of selected coefficients and standard deviations across the relevant fits.

Figure 9 contains the Q-Q plot. The broader-environment discussion explains how Figures 5 and 6 account for modeled national and geographic differences. The discussion connects the education findings with the Trump campaign period and proposes distinct 2026 congressional and 2028 presidential extensions.

The discussion remains three short paragraphs. The report briefly explains the response transformation and omits the previous transformation-check end note. Figure 3 defines the 2003 USDA metro codes by the population of the metro area. Figure 5 draws both curves and intervals only over each setting's observed education range (up to 75.9% metro and 66.0% nonmetro), with an illustrative vote-share comparison linked to the logit coefficients in Table 6.

The main environment table gives election-specific model adjustments relative to 2012, with an independent reconstruction from full conditional predictions. Figure 7 shows the five highest and five lowest estimated state intercepts plus California. Figure 8 compares observed shares, M5 fits, and anchored SVM-adjusted 2020 to 2024 shifts for the four largest counties by baseline population. Figure 9, its interpretation, and the discussion share a page. The [preceding draft](notes/draft_history/2026-11-17_before_appendix_revision/analysis.Rmd) is preserved.

The report includes a 2020–2024 sensitivity analysis using the Atlas 2018 Social Vulnerability Metric bridge score. It matches the county records by FIPS and state, then fits both models to the same county changes. The estimates are in `output/audit/svm_sensitivity.csv`. The earlier sensitivity fits remain in the [pre-edit draft snapshot](notes/draft_history/2026-11-17_before_editorial_revision/analysis.Rmd).

## Files

- `code/analysis.Rmd`: the single editable analysis/report/plot file.
- `code/00_setup.R`: packages, paths, and study constants.
- `code/01_download_data.py`: public-source collection using Python's standard library, including official Census bulk files. It resumes verified downloads and limits its request rate.
- `code/02_prepare_data.R`: source reconciliation, geography and voting-mode audits, demographic construction, and within/between centering.
- `code/03_source_inventory.R`: compact source inventory and optional full checksum validation.
- `code/run_project.R`: download, prepare, and render entry point.
- `analysis_plan.md`: research decisions recorded before election-model fitting.
- `data/raw/`: source snapshots, raw ACS cells and MOEs, version metadata, hashes, and exact retrieval URLs.
- `data/processed/county_panel.csv`: human-readable analysis data.
- `output/audit/`: sample flow, source checks, model comparisons, coefficients, and diagnostics.
- `output/models/`: automatically validated model caches for quick narrative and plot revisions.
- `notes/`: the earlier topic-comparison memo.

## Run

On this computer, from this project folder:

```powershell
& 'C:\Program Files\R\R-4.4.2\bin\Rscript.exe' --vanilla code/run_project.R --offline
```

Omit `--offline` to fetch missing inputs. For another computer, install R and the packages named in `code/00_setup.R`; use a working Pandoc and XeLaTeX installation for PDF output. Set `STAT35800_PYTHON` to a Python 3 executable if the runner cannot locate one. Python needs no extra packages. No packages are automatically installed or upgraded. `--prepare-only` stops after preparing the observed data; `--html-only` renders HTML without requiring LaTeX.

Once the data exist, ordinary RStudio knitting of `code/analysis.Rmd` uses cached fits and does not redownload data. Changing a model formula or its data automatically invalidates that model's cache. Narrative and plot edits leave matching numerical fits reusable.

If an older local cache is missing the Atlas file, run `python code/01_download_data.py --svm-only` from the project folder before knitting offline. This saves the county bridge file and its source metadata under `data/raw/svm/`.

Add `--verify-sources` to the runner to recompute every cached source's SHA-256 hash. The root `sources.csv` records exact source URLs and hashes. Large raw downloads and fitted-model caches are excluded from version control by this project's `.gitignore`; they remain available locally.

## Scope and provenance

The main geographic scope is 47 contiguous states, excluding Connecticut because of changing county equivalents and excluding Bedford's changing county/city units. Missing values are not invented. Racial and age effects are county contextual associations, not individual voting effects. The first report uses approximate model-based uncertainty and clearly identifies extensions that have not yet been executed.

The Census API requires a key, so this project uses official public summary-file downloads. The canonical MEDSL download requires a guestbook; its data are retrieved from a pinned public rehost with the canonical citation and retrieval route both disclosed. The 2022 ACS bulk cache retains exact county rows and separately records whole-source and saved-subset hashes.

## Previous project

The entire prior MLB project is preserved under [the dated archive](../Archived%20Projects/2026-11-17_mlb_salary/README.md), including all earlier code, data, models, and reports. The original assignments remain unchanged.
