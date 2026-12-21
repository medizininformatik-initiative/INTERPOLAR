test_that("biometry review overlays V20 and V21 without changing archived values", {
  assets <- testthat::test_path("../../../submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata")
  env <- new.env(parent = globalenv())
  sys.source(file.path(assets, "select-cohort-template.R"), env)
  sys.source(file.path(assets, "cohort-review.R"), env)
  sys.source(file.path(assets, "render-cohort-html.R"), env)
  expect_true(endsWith(env$selectCohortTemplate(assets), "_v21.xlsx"))
  released <- openxlsx::read.xlsx(file.path(assets, env$cohortTemplates[["released"]]), sheet = 2, colNames = FALSE, skipEmptyRows = FALSE, skipEmptyCols = FALSE)
  table <- as.data.frame(matrix("", nrow(released) - 4L, 14L))
  names(table) <- c("Characteristic", as.character(released[4, 2:14]))
  table[[1]] <- trimws(released[-(1:4), 1])
  table[2, 3:4] <- "9876543"
  table[5, 2:3] <- c("<5", "0")

  root <- tempfile("cohort-review-")
  on.exit(unlink(root, recursive = TRUE))
  dir.create(file.path(root, "regular"), recursive = TRUE)
  manifest <- data.frame(
    source = "regular", ward = "Test", phase = "BS", fas = "1", title = "Demo", period = "Test",
    ward_description = "Test", file = "table.csv", definition_status = "ok"
  )
  data.table::fwrite(manifest, file.path(root, "regular", "cohort_manifest.csv"))
  data.table::fwrite(table, file.path(root, "regular", "table.csv"))
  file.create(file.path(root, "regular", "cohort_quality.csv"))
  archive <- file.path(root, "Cohort_Description_example.zip")
  zip::zip(archive, files = "regular", root = root, mode = "mirror")
  before <- tools::md5sum(archive)
  target <- file.path(root, "out")
  args <- c(file.path(assets, "render-cohort-html.R"), archive, target, "--review")
  expect_identical(system2(file.path(R.home("bin"), "Rscript"), shQuote(args)), 0L)
  expect_identical(tools::md5sum(archive), before)
  expect_identical(list.files(target), "Cohort_Description_example_Review.html")
  html <- readLines(list.files(target, full.names = TRUE), encoding = "UTF-8")
  expect_true(any(grepl('id="load-comments"', html, fixed = TRUE)))
  expect_true(any(grepl('id="download-comments"', html, fixed = TRUE)))
  expect_true(any(grepl("^report[.]commentId = '[a-f0-9]{64}';$", html)))
  expect_true(any(grepl("async function reviewCommentCells(", html, fixed = TRUE)))
  report <- jsonlite::fromJSON(html[startsWith(html, '{"run":')], simplifyVector = FALSE)
  decode <- function(data) jsonlite::fromJSON(memDecompress(base64enc::base64decode(data$rows), type = "gzip", asChar = TRUE))
  expect_identical(unname(decode(report$views[[1]])), unname(as.matrix(table)))
  local <- decode(report$review$local)
  expect_identical(local$old[6, 4], "x")
  expect_identical(local$current[6, c(4, 20)], c("–", "N:C, n:C"))
  expect_match(local$current[6, 18], "exclude all cases of a patient")
  expect_match(local$current[7, 18], "overlapping hospital stays")
  expect_match(local$current[885, 19], "only to the new case")
  expect_match(local$current[885, 20], "n:C")
  expect_identical(local$current[9, 20], "Minimum:C, Maximum:C")
  expect_identical(local$meta[c(27, 59, 60), 2], rep("C", 3))
  expect_match(local$current[124, 17], "No case is missing")
  expect_match(local$current[125, 18], "18 <= age <= 40", fixed = TRUE)
  expect_match(local$current[124, 20], "Missing:C, N:C, Value:C")
  expect_match(local$current[266, 20], "Characteristic:D")
  expect_false(grepl("with at least one", local$current[266, 1]))
  expect_identical(local$current[24, 16], "Export permitted for N ≥ 5.")
  expect_true(any(grepl("blood and blood", report$review$local$sections[["351"]])))
  global <- decode(report$review$global)
  expect_match(global$current[6, 16], "exclude all cases of a patient")
  expect_identical(global$current[7, 20], "N:C")
  expect_identical(global$current[20, 20], "Missing:T, N:T, n:T")
  expect_identical(global$meta[33, 2], "D")
  expect_identical(global$current[365, 20], "NEW")
  expect_true("On first INTERPOLAR ward" %in% report$review$global$sections[["66"]])
  context <- list(headers = names(table), labels = table[[1]])
  expect_error(env$checkCohortReviewInput(table[-1, ], context, "short.csv"), "short.csv")
  expect_error(env$checkCohortReviewInput(table[, -3], context, "columns.csv"), "columns.csv")
})

test_that("a comment export identifies its source independently of the HTML filename", {
  assets <- testthat::test_path("../../../submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata")
  env <- new.env(parent = globalenv())
  sys.source(file.path(assets, "render-cohort-html.R"), env)
  identifier <- function(site = "A", run = "first", value = "42") {
    path <- tempfile(fileext = ".html")
    on.exit(unlink(path))
    view <- list(selection = list(site = site), rows = env$encodeCohortRows(matrix(value)))
    env$writeCohortHTML(list(view), run, path, rules = NULL)
    grep("^report[.]commentId =", readLines(path, encoding = "UTF-8"), value = TRUE)
  }
  original <- identifier()
  expect_length(original, 1)
  expect_identical(identifier(), original)
  expect_false(identical(identifier(site = "B"), original))
  expect_false(identical(identifier(run = "second"), original))
  expect_false(identical(identifier(value = "43"), original))
})

test_that("the embedded comment CSV preserves cell selections and rejects incompatible records", {
  node <- Sys.which("node")
  skip_if(!nzchar(node), "Node.js is needed to exercise the embedded JavaScript")
  assets <- testthat::test_path("../../../submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata")
  env <- new.env(parent = globalenv())
  sys.source(file.path(assets, "render-cohort-html.R"), env)
  script <- tempfile(fileext = ".mjs")
  on.exit(unlink(script))
  writeLines(c(
    r"---(
import assert from 'node:assert/strict';
const fields = [['site', 'Standort'], ['ward', 'Station']];
const report = {run: 'Standortvergleich', commentId: 'original'};
const deliveries = {A: {run: 'run-A'}, B: {run: 'run-B'}};
const views = ['A', 'B'].map(site => ({selection: {site, ward: 'Test'}, headers: ['Characteristic', 'N']}));
const decodeRows = async () => [['Group', ''], ['Cases', '42']];
const formatCell = value => value;
)---",
    env$cohortCommentCsvScript,
    r"---(
const messages = ['=1+2; "Größe"\nZweite Zeile', "'=Text", '+Kopf', 'Abschnitt'];
const targets = [
  ...views.map(view => standardCommentCell(view, 'N', 6, ['Cases', '42'])),
  standardCommentCell(views[0], 'N'),
  standardCommentCell(views[0], 'Characteristic', 5, ['Group', ''])
];
const entries = targets.map((target, i) => ({target, text: messages[i], reviewer: 'AA', kind: 'Kommentar'}));
entries.push({target: targets[3], reviewer: 'AA', kind: 'Geprüft', text: ''});
const csv = commentCsv(entries);
assert.ok(csv.includes("\"'=1+2"));
const restored = await readComments('\uFEFF' + csv);
assert.deepEqual([...restored.values()], entries);
assert.equal(commentCsv(restored), csv);
assert.deepEqual(await resolveEntries(entries.map(compactEntry)), entries);
assert.ok(!JSON.stringify(entries.map(compactEntry)).includes('42'));
assert.equal((await readComments(commentCsv([]))).size, 0);
await assert.rejects(readComments(commentCsv([]).replace('original', 'other')));
await assert.rejects(readComments(commentCsv([]).replace('"";""', '"unexpected";""')));
await assert.rejects(readComments(csv.replace('original', 'other')));
await assert.rejects(readComments(commentCsv([{...entries[0], kind: 'Geprüft', text: ''}])));
await assert.rejects(readComments(csv.slice(0, -4)));
await assert.rejects(readComments(csv.replace('run-B', 'another-run')));
await assert.rejects(readComments(csv.replace('"42"', '"43"')));
await assert.rejects(readComments(commentCsv([...entries, entries[0]])));
const legacy = [legacyHeader, [...commentFields(targets[0]), messages[0]]]
  .map(row => row.map(csvField).join(';')).join('\r\n');
await assert.rejects(readComments(legacy));
assert.deepEqual([...(await readComments(legacy, () => 'AA')).values()], [entries[0]]);
const other = indexEntries([{...entries[0], reviewer: 'BB', text: 'Other reviewer'}]);
const combined = await mergeComments(restored, other);
assert.equal(combined.size, entries.length + 1);
assert.equal((await mergeComments(combined, other)).size, combined.size);
const changed = indexEntries([{...entries[0], text: 'Revised'}]);
assert.equal(await mergeComments(combined, changed, () => 'cancel'), null);
assert.deepEqual(await mergeComments(combined, changed, () => 'keep'), combined);
const revised = await mergeComments(combined, changed, () => 'replace');
assert.equal([...revised.values()][0].text, 'Revised');
assert.equal([...combined.values()][0].text, messages[0]);
assert.deepEqual(await readComments(commentCsv(revised)), revised);
)---"
  ), script, useBytes = TRUE)
  expect_identical(system2(node, shQuote(script)), 0L)
})
