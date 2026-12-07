test_that("a batch publishes successful ZIPs and continues after an analysis fails", {
  root <- tempfile("analysis-batch-")
  dir.create(root)
  withr::local_dir(root)
  withr::defer(unlink(root, recursive = TRUE))
  submodules <- c("Cohort_Description", "Statistical_Reports", "Database_Quality_Analysis")
  for (submodule in submodules) {
    dir.create(file.path(DATAPROCESSOR_MANUAL_START_PATH, submodule), recursive = TRUE)
  }
  writeLines(
    'analyses = ["cohort-description", "statistical-reports", "database-quality-analysis"]',
    file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml")
  )

  testthat::local_mocked_bindings(
    getReleaseVersion = function() "2.2.2",
    createDIRS = function(module_name) {
      dirs <- list(global_dir = "outputGlobal/dataprocessor", local_dir = "outputLocal/dataprocessor")
      dir.create(file.path(dirs$global_dir, "reports"), recursive = TRUE)
      dir.create(file.path(dirs$local_dir, "log"), recursive = TRUE)
      dirs
    },
    .package = "etlutils"
  )
  # The worker produces an archive before failing to exercise output isolation.
  writeLines(c(
    "analysis <- commandArgs(trailingOnly = TRUE)[[1L]]",
    'job <- Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_JOB")',
    'reports <- file.path("outputLocal", "dataprocessor", ".work", job, "staging", "reports")',
    "dir.create(reports, recursive = TRUE)",
    "setwd(reports)",
    'writeLines("count", "result.csv")',
    'seconds <- as.numeric(Sys.getenv("INTERPOLAR_DATAPROCESSOR_RUN_TIME"))',
    'time <- format(as.POSIXct(seconds, origin = "1970-01-01"), "%Y-%m-%d_%H-%M-%S", tz = "Europe/Berlin")',
    'utils::zip(paste0(analysis, "_", time, ".zip"), "result.csv", flags = "-qT")',
    'quit(status = if (analysis == "statistical-reports") 1L else 0L)'
  ), "worker.R")

  expect_identical(processDataCommandLine("worker.R", "batch"), 1L)
  global <- "outputGlobal/dataprocessor/reports"
  archives <- list.files(global, pattern = "[.]zip$")
  expect_length(archives, 3L)
  failed_archive <- grep("^Statistical_Reports_", archives, value = TRUE)
  success <- setdiff(archives, failed_archive)
  expect_setequal(sub("_.*", "", success), c("cohort-description", "database-quality-analysis"))
  expect_length(unique(regmatches(archives, regexpr("[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9-]{8}", archives))), 1L)
  expect_length(list.files(
    "outputLocal/dataprocessor/.work/statistical-reports/staging/reports",
    pattern = "[.]zip$"
  ), 1L)
  expect_false(file.exists(file.path(global, "batch_errors.csv")))
  extracted <- "failed-archive"
  utils::unzip(file.path(global, failed_archive), exdir = extracted)
  expect_setequal(list.files(extracted), c("run_summary.csv", "SHA256SUMS"))
  errors <- data.table::fread(file.path(extracted, "run_summary.csv"))
  expect_identical(errors$analysis, "Statistical_Reports")
  expect_identical(errors$status, "failed")
  expect_identical(errors$error_category, "analysis_failed")
  expect_identical(errors$exit_code, 1L)

  # A single manual invocation does not parse the release TOML.
  writeLines("invalid TOML", file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml"))
  unlink(c("outputLocal", "outputGlobal"), recursive = TRUE)
  expect_identical(processDataCommandLine("worker.R", "statistical-reports"), 1L)
  expect_length(list.files(global), 1L)
})

test_that("batch configuration rejects unknown and repeated analyses before running", {
  config <- tempfile(fileext = ".toml")
  withr::defer(unlink(config))
  writeLines('analyses = ["statistical-reports", "missing"]', config)
  expect_error(readBatchAnalyses(config, "Statistical_Reports"), "distinct manual submodules")
  writeLines('analyses = ["statistical-reports", "statistical-reports"]', config)
  expect_error(readBatchAnalyses(config, "Statistical_Reports"), "distinct manual submodules")
})
