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
    'time <- Sys.getenv("INTERPOLAR_DATAPROCESSOR_RUN_TIME")',
    'utils::zip(paste0(analysis, "_", time, ".zip"), "result.csv", flags = "-qT")',
    'quit(status = if (analysis == "statistical-reports") 1L else 0L)'
  ), "worker.R")

  expect_identical(processDataCommandLine("worker.R", "batch"), 1L)
  global <- "outputGlobal/dataprocessor/reports"
  archives <- list.files(global, pattern = "[.]zip$")
  expect_length(archives, 2L)
  expect_setequal(sub("_.*", "", archives), c("cohort-description", "database-quality-analysis"))
  expect_length(unique(sub("^[^_]+_", "", archives)), 1L)
  expect_length(list.files(
    "outputLocal/dataprocessor/.work/statistical-reports/staging/reports", pattern = "[.]zip$"
  ), 1L)
  errors <- data.table::fread(file.path(global, "batch_errors.csv"))
  expect_identical(errors$analysis, "statistical-reports")
  expect_identical(errors$error, "analysis_failed")
  expect_identical(errors$exit_code, 1L)
})

test_that("batch configuration rejects unknown and repeated analyses before running", {
  config <- tempfile(fileext = ".toml")
  withr::defer(unlink(config))
  writeLines('analyses = ["statistical-reports", "missing"]', config)
  expect_error(readBatchAnalyses(config, "Statistical_Reports"), "distinct manual submodules")
  writeLines('analyses = ["statistical-reports", "statistical-reports"]', config)
  expect_error(readBatchAnalyses(config, "Statistical_Reports"), "distinct manual submodules")
})
