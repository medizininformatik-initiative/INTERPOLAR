# Cohort Description

The module generates all seven FAS (1, 2.1, 2.2, 3, 4, 4.1, 4.2) for every
analysis ward and study, including empty combinations: 35 CSV tables per station in a full run.
BS, CRS A and CRS B use the regular snapshot; TRS and RES use the Broad Consent snapshot.
TRS includes available Broad Consent cases admitted from 1 January 2023 through
31 December 2026. RES uses the CRS B eligibility rules on the Broad Consent snapshot.

## Prepare the databases

Start PostgreSQL and list the available snapshots:

```sh
docker compose up -d cds_hub
./ip-snapshot.sh list
```

Activate each snapshot if its database is not already listed as activated:

```sh
./ip-snapshot.sh activate snap01_20261125_pseud
./ip-snapshot.sh activate snap01_20261125_pseud_broad_consent
```

Replace these example snapshot names with the names shown by `list`.
If the Broad Consent snapshot still needs to be created from the activated
pseudonymized snapshot, use:

```sh
./ip-snapshot.sh create-broad-consent snap01_20261125_pseud
```

This leaves the BC database activated. Both databases use the same PostgreSQL service.
See [snapshot operation](../../../../Database_Snapshot.md) for the complete workflow.

## Configure and run

Set the actual database names in this module's `database.toml`:

```toml
[sources.regular]
DB_NAME = "ip_snap01_20261125_pseud"

[sources.broad_consent]
DB_NAME = "ip_snap01_20261125_pseud_broad_consent"
```

Select the database produced by the Broad Consent workflow as `broad_consent`.
Connection settings inherit from the normal database configuration. Configure
ward phase dates, department and ward type in `dataprocessor_config.toml`, and
provide the normal WP7 input repository.

For CRS B and RES, set each ward’s `phase_b_end` to its last study date
(e.g. `2026-08-31`) or an exclusive timestamp (e.g. `2026-09-01 00:00:00`).
The four-week discharge deadline still uses the latest end at the site.
If you use `COMBINE_WARDS_FOR_ANALYSIS_1`, contacts on `additional_wards`
count under `regular_ward` with its phase dates, department and ward type.

Run from the repository root:

```sh
docker compose run --build --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R cohort-description
```

The full run checks both database connections before analysis. It then runs each
source in its own R process and releases its memory before starting the next source.
Both sources share one output run and count as one run for output retention.
Their logs are `dataprocessor-regular-log.txt` and `dataprocessor-broad_consent-log.txt`
in `outputLocal/dataprocessor/log/`.
For an explicit partial run, append `database-source=regular` or
`database-source=broad_consent`. Only the selected database is required.

The console shows loading/calculation steps and their durations. During export,
it shows file x of y for the current source, station, study and FAS.

## Results

A successful run creates one `Cohort_Description_*.zip` in
`outputGlobal/dataprocessor/`. The ZIP contains the aggregate CSV tables,
a manifest and quality summary for each source, and `SHA256SUMS` for the CSVs.
A full run contains both `regular/` and `broad_consent/`. A partial run contains
the selected source. Extract the ZIP and run `shasum -a 256 -c SHA256SUMS` from
the extracted directory to check the CSVs.

Open the HTML file in `outputLocal/dataprocessor/reports/cohort_description/`
to view the same cohort tables locally. Select the data source, station, study
and FAS. The HTML opens directly in a browser. `NA` denotes an unavailable
statistic. Per-case counts include every case in the selected group. No
qualifying records means zero. Minimum and maximum require at least five
evaluable cases.

Click or right-click a cell and choose **Kommentar hinzufügen** to open the
comment editor. **Kommentare prüfen** shows comments from all selections in the
run. Review them there and download the separate CSV before closing the page.

See the [calculation rules](calculation-rules.md) for the medication analysis and hospital admission rows.

Local ID diagnostics are written to
`outputLocal/dataprocessor/diagnostics/cohort_description/<source>/unlinked_station_contacts.csv`.
The log records only the excluded row count and file path.

`algorithmic_mrps_by_first_meda_timing.csv` counts FAS 1 cases and stored algorithmic MRPs by
station, study and timing of the first completed MedA of the hospital case.
It includes MRPs without a completed review.


Broad Consent cases require the hospital Encounter and Patient resource.
Contacts without a hospital case reference are excluded. If such a contact
could be the first IP stay of an otherwise linked case, that case is also excluded.
The log reports aggregate counts. Local details are written to
`unavailable_hospital_cases.csv` and `unavailable_patients.csv` in the
Broad Consent diagnostics folder.

### Recreate the HTML from an extracted ZIP

From the INTERPOLAR checkout, run the renderer with the extracted result directory.
It reads the counting rules and template name from `count_rules.json` in the archive.
For older archives, the count tooltips indicate that the rules were not archived.
The required R packages are `data.table`, `jsonlite`, `base64enc` and `digest`.

```sh
Rscript R-dataprocessor/submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata/render-cohort-html.R /path/to/extracted-result
```

Open the resulting `Kohortenbeschreibung.html` in your browser. To retain the run
name in the comments CSV, use the ZIP filename without `.zip` as the extraction
directory name.

The renderer checks the CSVs against `SHA256SUMS`. A changed table remains
visible with a warning above it. The file check summary lists paths for
changed and missing files. The checksum list records the SHA-256 digest
and relative path for each exported CSV and the archived counting rules.

### Maintain the cohort template

Keep cohort workbooks in `R-Cohort_Description/inst/extdata`. The regular
export uses V21 for INTERPOLAR 2.4.0. Keep V20 for the 2.3.0 comparison. In
`IP-weit (lokal expandiert)`, the labels are in column A and the `x` markers
in B–N select the statistics to export. Columns X–Z identify the metric,
gender group and age group for each result row. A group of 0 includes all
cases for that dimension.


The viewer reads columns Q–S of the selected workbook in `inst/extdata` for
Missing Information, N and n. In each rule cell, a line containing `---`
separates the explanation from its technical definition. Expanded age and
gender rows use the corresponding rule with their subgroup filter.
