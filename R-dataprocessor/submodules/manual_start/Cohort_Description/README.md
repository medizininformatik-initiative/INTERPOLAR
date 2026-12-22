# Cohort Description

The module generates all seven FAS (1, 2.1, 2.2, 3, 4, 4.1, 4.2) for every
analysis ward and study, including empty combinations: 35 CSV tables per station in a full run.
BS, CRS A and CRS B use the regular snapshot; TRS and RES use the Broad Consent snapshot.
TRS includes available Broad Consent cases admitted from 1 January 2023 through
31 December 2026. RES uses the CRS B eligibility rules on the Broad Consent snapshot.

Already have a result ZIP? Go straight to [Create reports from an existing export](#create-reports-from-an-existing-export).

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
statistic. For ATC and LOINC counts through the first completed MedA,
a missing assessment period counts as missing information. A valid period
without qualifying records counts as zero. Mean, standard deviation, median, quartiles, minimum
and maximum require at least five evaluable cases per row, including dates.
The matching Excel workbook is in the same folder.

Enter your initials in **Kürzel**. Click a circle to mark a section as checked.
Click or right-click a cell, choose **Kommentar hinzufügen** and confirm with
**Kommentar übernehmen**. [Save your work](#save-and-resume-a-review) before
closing the tab.

See the [calculation rules](calculation-rules.md) for the medication analysis and hospital admission rows.

Open **Details → Fallauswahl und Ausschlüsse** to see how many patients and cases
were excluded because hospital stays overlapped. Counts cover all wards of the
selected source. The same counts are in `cohort_quality.csv` in the ZIP.

The ZIP's `README.txt` lists the local diagnostic files for each source under
`outputLocal/dataprocessor/diagnostics/cohort_description/<source>/`.
`overlapping_hospital_cases.csv` identifies the affected hospital stays and
`unlinked_station_contacts.csv` lists unmatched ward contacts. Keep these files
at the site. See the [exclusion rules](calculation-rules.md#overlapping-hospital-stays).

`algorithmic_mrps_by_first_meda_timing.csv` counts FAS 1 cases and stored algorithmic MRPs by
station, study and timing of the first completed MedA of the hospital case.
It includes MRPs without a completed review.


Broad Consent cases require the hospital Encounter and Patient resource.
Contacts without a hospital case reference are excluded. If such a contact
could be the first IP stay of an otherwise linked case, that case is also excluded.
The log reports aggregate counts. Local details are written to
`unavailable_hospital_cases.csv` and `unavailable_patients.csv` in the
Broad Consent diagnostics folder.

## Create reports from an existing export

Run the following commands from the INTERPOLAR repository root. The generator
reads the exported data locally and leaves the ZIP unchanged.

### Folder of ZIPs

To read exports from `~/Downloads` and write reports to `~/Reports`, run

```sh
Rscript R-dataprocessor/submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata/render-cohort-html.R ~/Downloads ~/Reports
```

For each direct subfolder, the generator selects the newest
`Cohort_Description_*.zip` anywhere in that subtree by the timestamp in its
name. ZIPs directly in the source folder form one additional group.

Open `~/Reports/Standortvergleich.html` for the combined view or
`~/Reports/outputGlobal_Gesamt.xlsx` for the workbook. Each selected ZIP
also gets its own HTML report in the corresponding subfolder.

For a different selection, append one of these options. Both produce
individual HTML and Excel reports.

- `--latest` selects one ZIP across the entire directory tree.
- `--all` processes every matching ZIP.

### Single ZIP or extracted result

Replace the example filename with your ZIP name and run

```sh
Rscript R-dataprocessor/submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata/render-cohort-html.R ~/Downloads/Cohort_Description_example.zip
```

The HTML and Excel files appear beside the ZIP with the same base name.
For an extracted result, pass its folder instead. A folder with
`cohort_manifest.csv` in `regular/` or `broad_consent/` takes precedence
over ZIPs by default and produces `Kohortenbeschreibung.html` and
`Kohortenbeschreibung.xlsx`.

### Paths and requirements

Without an input path the generator uses the current directory. The optional
second path sets the output folder. Otherwise individual reports stay beside
their inputs and combined reports go into the source folder. Rerunning the
command replaces reports with the same name.

R creates the HTML reports and Excel summaries directly.
The required R packages are `data.table`, `jsonlite`, `base64enc`, `digest`,
`openxlsx` and `etlutils`. For the cross-site median analysis, also run once in R

```r
install.packages(c("metamedian", "metafor"))
```

The viewer reads archived counting rules from
`count_rules.json`. If an older export lacks these rules, the count tooltips
indicate this.

The renderer checks the CSVs against `SHA256SUMS`. A changed table remains
visible with a warning above it. The file check summary lists paths for
changed and missing files. The checksum list records the SHA-256 digest
and relative path for each exported CSV and the archived counting rules.

### Check plausibility and compare results

The generator checks each exported table separately. Hover over a highlighted
cell or focus it with the keyboard to see the reason and the compared values.
Open **Details** → **Plausibilität** and select a finding to jump to the cell.
Checks use the available counts, proportions, summary statistics and ward data.
Masked counts such as `<5` remain unknown. When `n` or `N` is masked, the local
CSV reports `NA` for the proportion and both 95% confidence limits.

The default folder command creates `Standortvergleich.html` even for one site.

If the same ZIP is selected for several sites, the report names all affected
sites and excludes those deliveries from the combined results and median
analysis. The original tables remain visible. Check the listed paths, correct
the site folders and run the command again.

- **Einzelstandorte** shows the original tables. Under **Details** → **Lieferungen und
  Standortvergleich**, choose an Excel row and a ward for each site.
  Downloaded comments include the site and run.
- **Lieferübersicht** lists missing deliveries and reasons for exclusions.
- **Standortvergleich** shows the supplied values by site and ward.
- **Gesamtkohorte** shows pooled results for approved site totals with matching
  definitions. Mean admission and discharge times for the hospital and first
  INTERPOLAR ward use Berlin time. Standard deviations are in days.
  The summary workbook places these timestamps in `mean_timestamp`.
  Ward values alone support comparison.
- **Metaanalyse** shows the proposed combined median and 95% confidence
  interval, each ward's weight and reasons for missing estimates. It uses
  at least two sites with usable ward results per measure. Results from
  2.3.0 and 2.4.0 are analysed separately. See the [calculation rules](calculation-rules.md#cross-site-medians).

Use the filters and search box to find a study, FAS or characteristic.

### Save and resume a review

Use a distinct **Kürzel** for each reviewer. The counter shows your checked
sections in the visible selection. Click a check mark to undo it.

1. Choose **Kommentare prüfen** → **Kommentare herunterladen**. The timestamped
   CSV contains all comments and check marks. Confirm **CSV gespeichert** only
   after checking that the download succeeded.
2. To resume, open the same HTML, enter your initials and choose **Kommentare
   prüfen** → **Kommentare laden**. Select the latest unchanged CSV. Confirm
   to replace any work already in the tab.
3. To combine reviews, choose **Zusammenführen** and select one or more CSVs.
   Comments from different reviewers stay separate. If the same reviewer wrote
   two versions for one cell, choose which to keep. Download the combined CSV.

The tab uses temporary browser storage to restore work after a reload, including
an unfinished comment. If storage is unavailable, the page displays a warning.
Always save the CSV before closing the tab. A CSV from a different report is
rejected. For older CSVs without a report identifier, verify the source yourself
before entering the original reviewer's initials.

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

## Special case for biometricians only

Use `--review` to check the proposed 2.4.0 definitions (V21) against the
2.3.0 definitions (V20). The numbers come from your 2.3.0 export. The
generator creates a separate HTML file and does not recalculate the values.

From the INTERPOLAR repository root, run

```sh
Rscript R-dataprocessor/submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata/render-cohort-html.R ~/Downloads ~/Reports --review
```

You can replace `~/Downloads` with a ZIP or an extracted result folder.
Open the matching `_Review.html` file under `~/Reports`. With multiple groups,
the default folder selection also creates `Biometrie_Review.html` for
switching between sites.

1. Choose **Lokal** for local results or **INTERPOLAR-weit** for the planned
   cross-site analysis on sheet 3. Dots mark planned output cells. You can
   comment on these cells even though they have no values.
2. Open **Hinweise & Regeln** for the selected sheet’s general rules.
   Select **Nur Änderungen** to focus on changes. Hover over a marked cell
   to compare both versions. Blue (T) marks wording changes, yellow (D)
   definitions, orange (C) calculation rules and green (NEW) new measures.
   Purple (A) refers to the first occurrence of the same change.
   Select **Änderungen ohne Wiederholungen** to skip repeated changes.
3. Enter your **Kürzel**. In **Alle Zeilen**, click the circle beside a section
   or rule to mark it as checked. Local results are tracked per site, station,
   data source, study and FAS. Rules and the planned cross-site sheet are shared.
4. Click or right-click a cell, choose **Kommentar hinzufügen** and confirm
   with **Kommentar übernehmen**. Use **Kommentare prüfen** to
   [save, resume or combine reviews](#save-and-resume-a-review) across all sites
   and sheets.

The review CSV includes the worksheet, cell address, definitions, selection and
comments. It omits result values. Check the free text before sharing the CSV.
Keep the HTML local.
