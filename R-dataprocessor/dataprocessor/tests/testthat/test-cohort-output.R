test_that("cohort archive publishes both completed sources with CSV checksums", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  hooks <- loadManualSubmodule(project)
  root <- tempfile("cohort-archive-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  cohort_dir <- file.path(module_dirs$global_dir, "reports", "cohort_description")
  sources <- c("regular", "broad_consent")
  for (source in sources) {
    directory <- file.path(cohort_dir, source)
    diagnostics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", source)
    dir.create(directory, recursive = TRUE)
    dir.create(diagnostics, recursive = TRUE)
    writeLines(c("Characteristic,N", "Cases,<5"), file.path(directory, "example.csv"))
    writeLines(c("check,count", "example,0"), file.path(directory, "cohort_quality.csv"))
    data.table::fwrite(data.table::data.table(
      file = "example.csv", source = source, ward = "A", phase = "BS", fas = "FAS 1",
      title = "</script>", period = "period", ward_description = "ward"
    ), file.path(directory, "cohort_manifest.csv"))
    writeLines(c("status", "completed"), file.path(diagnostics, "cohort_run_metrics.csv"))
  }
  empty_tables <- file.path(module_dirs$global_dir, "tables", "empty")
  dir.create(empty_tables, recursive = TRUE)
  unrelated <- file.path(module_dirs$global_dir, "data", "other.txt")
  dir.create(dirname(unrelated))
  writeLines("keep", unrelated)
  writeLines("obsolete", file.path(cohort_dir, "Kohortenbeschreibung.txt"))
  metrics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", "regular", "cohort_run_metrics.csv")
  writeLines(c("status", "running"), metrics)
  expect_error(hooks$publish(module_dirs, sources, "context"), "incomplete")
  writeLines(c("status", "completed"), metrics)
  html <- hooks$publish(module_dirs, sources, "context")
  archive <- file.path(module_dirs$global_dir, "Cohort_Description_context.zip")
  members <- as.vector(outer(sources, c("example.csv", "cohort_manifest.csv", "cohort_quality.csv"), file.path))
  expect_setequal(utils::unzip(archive, list = TRUE)$Name, c(members, "count_rules.json", "README.txt", "run_summary.csv", "SHA256SUMS"))
  expect_true(file.exists(html))
  expect_false(dir.exists(cohort_dir))
  expect_false(dir.exists(dirname(empty_tables)))
  expect_true(file.exists(unrelated))
  extracted <- file.path(root, tools::file_path_sans_ext(basename(archive)))
  utils::unzip(archive, exdir = extracted)
  sums <- readLines(file.path(extracted, "SHA256SUMS"))
  expect_setequal(substring(sums, 67L), c(members, "count_rules.json", "README.txt", "run_summary.csv"))
  expect_identical(substr(sums[1L], 1L, 64L), digest::digest(
    file = file.path(extracted, substring(sums[1L], 67L)),
    algo = "sha256"
  ))
  data <- readLines(html, encoding = "UTF-8")
  data <- jsonlite::fromJSON(data[startsWith(data, '{"run":')], simplifyVector = FALSE)
  expect_length(data$views, 2L)
  expect_identical(data$views[[1L]]$selection$title, "</script>")
  rows <- memDecompress(base64enc::base64decode(data$views[[1L]]$rows), type = "gzip", asChar = TRUE)
  expect_identical(jsonlite::fromJSON(rows)[1L, 2L], "<5")

  script <- file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R")
  script_copy <- file.path(extracted, basename(script))
  expect_true(file.copy(script, script_copy))
  expect_true(file.copy(file.path(dirname(script), "select-cohort-template.R"), extracted))
  newer <- openxlsx::loadWorkbook(file.path(dirname(script), data$countRules$template))
  openxlsx::writeData(newer, "IP-weite Population (lokal)", "Different denominator\n---\nNew rule.",
    startCol = "R", startRow = 31, colNames = FALSE
  )
  openxlsx::saveWorkbook(newer, file.path(extracted, "z-newer.xlsx"))
  withr::with_dir(extracted, {
    expect_identical(system2(file.path(R.home("bin"), "Rscript"), basename(script_copy)), 0L)
  })
  standalone_html <- readLines(file.path(extracted, "Kohortenbeschreibung.html"), encoding = "UTF-8")
  standalone <- jsonlite::fromJSON(standalone_html[startsWith(standalone_html, '{"run":')], simplifyVector = FALSE)
  expect_identical(standalone$run, data$run)
  expect_identical(standalone$views, data$views)
  expect_identical(standalone$countRules, data$countRules)
  expect_identical(data$countRules$template, "Tabelle_INTERPOLARweite_Kohortenbeschreibung_2.4.0_v21.xlsx")
  gender <- data$countRules$texts[["31"]]
  expect_match(gender[["Missing Information"]], "within the selected cohort", ignore.case = TRUE)
  expect_false(grepl("Count cases with pat_gender = female", gender$N, fixed = TRUE))
  expect_match(gender$n, "Count cases with pat_gender = female", fixed = TRUE)
  expect_equal(data$countRules$rows[[227L]], 82)
  expect_equal(data$countRules$rows[[2581L]], 367)
  expect_match(data$countRules$texts[["82"]]$N, "enc_period_start", fixed = TRUE)
  # Excel comparison operators must survive both workbook parsing and HTML embedding.
  expect_match(data$countRules$texts[["82"]]$N, "enc_period_start <= meda_dat < enc_period_end", fixed = TRUE)
  expect_match(data$countRules$texts[["367"]]$n, "ret_id", fixed = TRUE)

  # A legacy archive has neither saved rules nor a corresponding checksum.
  unlink(file.path(extracted, "count_rules.json"))
  writeLines(sums[!endsWith(sums, "  count_rules.json")], file.path(extracted, "SHA256SUMS"))
  writeLines(c("Characteristic,N", "Cases,999"), file.path(extracted, "regular", "example.csv"))
  unlink(file.path(extracted, "broad_consent", "example.csv"))
  withr::with_dir(extracted, {
    expect_identical(system2(file.path(R.home("bin"), "Rscript"), basename(script_copy)), 0L)
  })
  standalone_html <- readLines(file.path(extracted, "Kohortenbeschreibung.html"), encoding = "UTF-8")
  standalone <- jsonlite::fromJSON(standalone_html[startsWith(standalone_html, '{"run":')], simplifyVector = FALSE)
  expect_null(standalone$countRules)
  expect_identical(standalone$checks[["regular/example.csv"]], "Prüfsumme weicht ab")
  expect_identical(standalone$checks[["broad_consent/example.csv"]], "Datei fehlt")
  changed <- memDecompress(base64enc::base64decode(standalone$views[[1L]]$rows), type = "gzip", asChar = TRUE)
  expect_identical(jsonlite::fromJSON(changed)[1L, 2L], "999")
})

test_that("report selection compares local and UTC runs and reserves original target names", {
  project <- testthat::test_path("../../../submodules/manual_start/Cohort_Description")
  renderer <- new.env(parent = baseenv())
  sys.source(file.path(dirname(project), "report-inputs.R"), renderer)
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  expect_identical(renderer$reportArguments(character()), list(input = ".", target = NULL, mode = "grouped"))
  expect_error(renderer$reportArguments(c("--all", "--latest")), "Usage")
  expect_error(renderer$reportArguments("--unknown"), "Usage")
  select <- function() renderer$selectReportArchives(root, "[.]zip$", "--latest")$path
  expect_error(select(), "No matching")
  local <- "Cohort_Description_2026-12-10_12-30-00.zip"
  utc <- "Cohort_Description_both_2026-12-10_12-00-00Z.zip"
  file.create(file.path(root, c(local, utc)))
  expect_identical(select(), utc)
  tied <- "Cohort_Description_both_2026-12-10_12-00-00Z_z.zip"
  file.create(file.path(root, tied))
  expect_identical(select(), tied)
  file.create(file.path(root, "unknown.zip"))
  expect_error(select(), "Cannot determine latest")
  paths <- c("a.zip", "a.zip", "a_2.zip", "a.zip")
  expect_identical(renderer$reportHtmlPaths(paths, root), file.path(root, c("a.html", "a_3.html", "a_2.html", "a_4.html")))
})
