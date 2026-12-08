test_that("manual filenames use local run time and the selected source names", {
  run_time <- as.POSIXct("2026-11-12 12:30:00", tz = "Europe/Berlin")
  context <- function(database, type = NA_character_) {
    buildManualOutputContext(database, type, "2.1.0-rc.1", run_time)
  }
  expect_identical(context("cds_hub_db"), "2026-11-12_12-30-00_toolchain-2.1.0-rc.1_live")
  expect_match(context("renamed_live", "live"), "_live$")
  expect_match(context("ip_snapshot_20260903"), "_snapshot_20260903$")
  expect_match(context("custom_snapshot", "pseudonymized_snapshot"), "_custom_snapshot$")
  expect_match(
    context(c("ip_snap01_20260903_pseud", "ip_snap01_20260903_pseud_broad_consent")),
    "_snap01_20260903_pseud_snap01_20260903_pseud_broad_consent$"
  )
  expect_error(context("../escape"), "Database name cannot be used")
  expect_error(
    buildManualOutputContext("cds_hub_db", NA_character_, "../secret", run_time),
    "Invalid toolchain release version"
  )
})

test_that("only outputs written by the current run receive provenance", {
  root <- tempfile("manual-output-")
  dir.create(root)
  previous_dir <- setwd(root)
  on.exit({
    setwd(previous_dir)
    unlink(root, recursive = TRUE)
  })
  module_dirs <- list(global_dir = "global", local_dir = "local")
  global_reports <- file.path(module_dirs$global_dir, "reports")
  local_tables <- file.path(module_dirs$local_dir, "tables")
  dir.create(global_reports, recursive = TRUE)
  dir.create(local_tables, recursive = TRUE)
  old_report <- file.path(global_reports, "old.xlsx")
  overwritten_report <- file.path(global_reports, "overwrite.xlsx")
  writeLines("old report", old_report)
  writeLines("old report", overwritten_report)
  before <- getManualOutputFiles(module_dirs)
  writeLines("replaced with new report content", overwritten_report)
  new_report <- file.path(global_reports, "summary.csv")
  reporting_html <- file.path(global_reports, "INTERPOLAR-Reporting.html")
  reporting_content <- charToRaw("<!doctype html><p>Example reporting table</p>")
  writeBin(reporting_content, reporting_html)
  local_report <- file.path(local_tables, "Example_Check_Result_local.xlsx")
  writeLines("new report", new_report)
  writeLines("local report", local_report)
  context <- "2026-11-12_11-30-00Z_toolchain-2.1.0_live"
  paths <- nameManualOutputs(before, module_dirs, context)
  expect_length(paths, 4L)
  expect_true(all(file.exists(paths)))
  expect_true(all(endsWith(paths, paste0("_live.", tools::file_ext(paths)))))
  expect_true(file.exists(old_report))
  expect_identical(readLines(paths[grepl("overwrite", paths)]), "replaced with new report content")
  archiveManualOutputs(paths, module_dirs, "Example_Check", context)
  archive_suffix <- paste0("_", context, ".zip")
  global_zip <- file.path(module_dirs$global_dir, paste0("Example_Check", archive_suffix))
  local_zip <- file.path(module_dirs$local_dir, "reports", paste0("Example_Check", archive_suffix))
  expect_setequal(
    utils::unzip(global_zip, list = TRUE)$Name,
    c(basename(paths[dirname(paths) == global_reports]), "README.txt", "run_summary.csv", "SHA256SUMS")
  )
  expect_equal(
    utils::unzip(local_zip, list = TRUE)$Name,
    c(basename(paths[dirname(paths) == local_tables]), "README.txt", "run_summary.csv", "SHA256SUMS")
  )
  extracted <- file.path(root, "extracted")
  utils::unzip(global_zip, exdir = extracted)
  archived_html <- list.files(extracted, pattern = "^INTERPOLAR-Reporting_live[.]", full.names = TRUE)
  expect_length(archived_html, 1L)
  expect_identical(readBin(archived_html, "raw", n = file.size(archived_html)), reporting_content)
  summary <- data.table::fread(file.path(extracted, "run_summary.csv"))
  expect_identical(summary$analysis, "Example_Check")
  expect_identical(summary$status, "completed")
  expect_gte(summary$elapsed_seconds, 0)
  expect_true(any(endsWith(readLines(file.path(extracted, "SHA256SUMS")), "  run_summary.csv")))
  expect_false(any(file.exists(paths)))
  expect_true(file.exists(old_report))
  expect_length(getChangedManualOutputFiles(getManualOutputFiles(module_dirs), module_dirs), 0L)
})

test_that("manual output collisions never overwrite an existing release", {
  root <- tempfile("manual-collision-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = root, local_dir = file.path(root, "local"))
  dir.create(file.path(root, "reports"), recursive = TRUE)
  paths <- file.path(root, "reports", c("summary.zip", "report.csv"))
  for (path in paths) writeLines("original", path)
  expect_error(archiveManualOutputs(paths, module_dirs, "Example", "context"), "individual reports")
  expect_false(file.exists(file.path(root, "Example_context.zip")))
  writeLines("existing", file.path(root, "Example_context.zip"))
  expect_error(archiveManualOutputs(paths[2L], module_dirs, "Example", "context"), "filename collision")
  expect_identical(readLines(file.path(root, "Example_context.zip")), "existing")
  expect_true(all(file.exists(paths)))
})

test_that("manual provenance is applied by the loader only after a successful run", {
  root <- tempfile("manual-loader-")
  on.exit(unlink(root, recursive = TRUE))
  manual_dir <- file.path(root, "manual", "Example_Analysis")
  automatic_dir <- file.path(root, "automatic")
  dir.create(manual_dir, recursive = TRUE)
  dir.create(automatic_dir)
  module_dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  dir.create(file.path(module_dirs$global_dir, "reports"), recursive = TRUE)
  report_path <- file.path(module_dirs$global_dir, "reports", "report.csv")
  writeLines(
    sprintf("writeLines('report', %s)", encodeString(report_path, quote = '"')),
    file.path(manual_dir, "Start.R")
  )
  testthat::local_mocked_bindings(
    DATAPROCESSOR_SUBMODULES_PATH = automatic_dir,
    DATAPROCESSOR_MANUAL_START_PATH = dirname(manual_dir),
    sourceAllSubmodules = function() NULL,
    sourceSubmoduleRFiles = function(...) NULL,
    getManualOutputContext = function() "context"
  )
  testthat::local_mocked_bindings(
    setSubmoduleName = function(...) NULL,
    removeSubmoduleName = function(...) NULL,
    initSubmoduleConstants = function(...) list(),
    catList = function(...) NULL,
    runLevel1 = function(label, code) force(code),
    .package = "etlutils"
  )
  rlang::local_bindings(MODULE_DIRS = module_dirs, .env = .GlobalEnv)
  expect_message(runSubmodules("example-analysis"), "Manual output archive:")
  expect_true(file.exists(file.path(module_dirs$global_dir, "Example_Analysis_context.zip")))
  expect_false(file.exists(report_path))

  writeLines(c(
    sprintf("writeLines('partial report', %s)", encodeString(report_path, quote = '"')),
    "stop('analysis failed')"
  ), file.path(manual_dir, "Start.R"))
  expect_error(runSubmodules("example-analysis"), "analysis failed")
  expect_true(file.exists(report_path))
  expect_true(file.exists(file.path(module_dirs$global_dir, "Example_Analysis_context.zip")))
})


test_that("provenance reads the selected database and the executing code version", {
  testthat::local_mocked_bindings(
    dbGetReadOnlyQuery = function(query, lock_id) {
      expect_match(query, "current_database()", fixed = TRUE)
      expect_match(query, "database_content_type", fixed = TRUE)
      expect_null(lock_id)
      data.frame(
        database_name = "ip_example_20260903_pseud",
        database_content_type = "pseudonymized_snapshot"
      )
    },
    getReleaseVersion = function() "2.2.0",
    .package = "etlutils"
  )
  expect_match(
    getManualOutputContext(),
    "_toolchain-2.2.0_example_20260903_pseud$"
  )
})

test_that("an archive can preserve relative report paths and filenames", {
  root <- tempfile("manual-nested-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = root, local_dir = file.path(root, "local"))
  files <- file.path(root, "reports", "combined", c("source-a", "source-b"), "result.csv")
  for (path in files) {
    dir.create(dirname(path), recursive = TRUE)
    writeLines("column", path)
  }
  archiveManualOutputs(files, module_dirs, "Example", "context", file.path("reports", "combined"))
  archive <- file.path(root, "Example_context.zip")
  expect_setequal(utils::unzip(archive, list = TRUE)$Name, c("source-a/result.csv", "source-b/result.csv", "README.txt", "run_summary.csv", "SHA256SUMS"))
  expect_false(any(file.exists(files)))
})

test_that("a manual CSV export can publish a checked ZIP without an HTML renderer", {
  root <- tempfile("manual-csv-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  member_directory <- file.path("reports", "example")
  member_root <- file.path(module_dirs$global_dir, member_directory)
  dir.create(member_root, recursive = TRUE)
  csv <- file.path(member_root, "result.csv")
  writeLines(c("count", "5"), csv)

  expect_null(publishManualCsvOutput(module_dirs, "Example", "context", member_directory, csv))
  zip <- file.path(module_dirs$global_dir, "Example_context.zip")
  expect_setequal(utils::unzip(zip, list = TRUE)$Name, c("result.csv", "README.txt", "run_summary.csv", "SHA256SUMS"))
  expect_false(dir.exists(member_root))
  expect_false(dir.exists(module_dirs$local_dir))
})


test_that("a run summary exports only approved timing fields and puts the total last", {
  steps <- tempfile(fileext = ".csv")
  withr::defer(unlink(steps))
  data.table::fwrite(data.table::data.table(
    phase = c("prepare", "private context", "analysis", "render"),
    start = c(100, 103, 105, 110), end = c(103, 104, 110, 111),
    status = c("completed", "completed", "failed", "private status"),
    message = "private log message"
  ), steps)
  summary <- manualRunSummary("Statistical_Reports", steps_path = steps)
  expect_identical(summary$record_type, c("step", "step", "run"))
  expect_identical(summary$phase, c("prepare", "analysis", ""))
  expect_identical(head(summary$elapsed_seconds, 2), c(3, 5))
  expect_false("message" %in% names(summary))
  expect_false(any(grepl("private", unlist(summary), fixed = TRUE)))
})


test_that("run times include the local winter or summer offset", {
  for (pair in list(c("2026-01-02", "13:00:00.000+01:00"), c("2026-07-02", "14:00:00.000+02:00"))) {
    started <- as.POSIXct(paste(pair[1L], "12:00:00"), tz = "UTC")
    summary <- manualRunSummary("Test", started = started, steps_path = NULL)
    expect_identical(summary$started_at, paste(pair[1L], pair[2L], sep = "T"))
  }
})
