test_that("a batch publishes successful ZIPs and continues after an analysis fails", {
  root <- tempfile("analysis-batch-")
  dir.create(root)
  withr::local_dir(root)
  withr::defer(unlink(root, recursive = TRUE))
  submodules <- c("Cohort_Description", "Statistical_Reports", "Database_Quality_Analysis")
  for (submodule in submodules) {
    dir.create(file.path(DATAPROCESSOR_MANUAL_START_PATH, submodule), recursive = TRUE)
  }
  hooks_dir <- file.path(DATAPROCESSOR_MANUAL_START_PATH, "Database_Quality_Analysis", "manual")
  dir.create(hooks_dir)
  writeLines("separate_sources <- TRUE", file.path(hooks_dir, "Run.R"))
  writeLines(
    'analyses = ["cohort-description", "statistical-reports", "database-quality-analysis"]',
    file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml")
  )

  # Start at the default and load a larger site limit through the parent entry point.
  rlang::local_bindings(MAX_DIR_COUNT = 5L, .env = .GlobalEnv)
  testthat::local_mocked_bindings(init = function() {
    assign("MAX_DIR_COUNT", 8L, envir = .GlobalEnv)
    invisible(list(MAX_DIR_COUNT = 8L))
  })
  testthat::local_mocked_bindings(
    getReleaseVersion = function() "2.2.2",
    createDIRS = function(module_name, manual_output) {
      expect_true(manual_output)
      expect_identical(etlutils:::getMaxDirCount(), 8L)
      dirs <- list(global_dir = "outputGlobal/dataprocessor", local_dir = "outputLocal/dataprocessor")
      dir.create(dirs$global_dir, recursive = TRUE)
      dir.create(file.path(dirs$local_dir, "log"), recursive = TRUE)
      dirs
    },
    .package = "etlutils"
  )
  # The worker produces an archive before failing to exercise output isolation.
  writeLines(c(
    "analysis <- commandArgs(trailingOnly = TRUE)[[1L]]",
    'job <- Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_JOB")',
    'reports <- file.path("outputLocal", "dataprocessor", ".work", job, "staging")',
    "dir.create(reports, recursive = TRUE)",
    "setwd(reports)",
    'writeLines(commandArgs(trailingOnly = TRUE)[-1L], "result.csv")',
    'seconds <- as.numeric(Sys.getenv("INTERPOLAR_DATAPROCESSOR_RUN_TIME"))',
    'time <- format(as.POSIXct(seconds, origin = "1970-01-01"), "%Y-%m-%d_%H-%M-%S", tz = "Europe/Berlin")',
    'utils::zip(paste0(job, "_", time, ".zip"), "result.csv", flags = "-qT")',
    'quit(status = if (analysis == "statistical-reports") 1L else 0L)'
  ), "worker.R")

  batch_args <- c("batch", "db-name=ip_regular_cli", "broad-consent-db-name=ip_bc_cli")
  expect_identical(processDataCommandLine("worker.R", batch_args), 1L)
  global <- "outputGlobal/dataprocessor"
  archives <- list.files(global, pattern = "[.]zip$")
  expect_length(archives, 4L)
  expect_setequal(list.files(global), archives)
  failed_archive <- grep("^Statistical_Reports_", archives, value = TRUE)
  success <- setdiff(archives, failed_archive)
  jobs <- c("cohort-description", "database-quality-analysis-regular", "database-quality-analysis-broad-consent")
  expect_setequal(sub("_.*", "", success), jobs)
  for (analysis in jobs) {
    archive <- file.path(global, grep(paste0("^", analysis, "_"), success, value = TRUE))
    utils::unzip(archive, exdir = analysis)
    expected <- "db-name=ip_regular_cli"
    if (analysis == "database-quality-analysis-broad-consent") expected <- "db-name=ip_bc_cli"
    if (analysis == "cohort-description") expected <- c(expected, "broad-consent-db-name=ip_bc_cli")
    expect_identical(readLines(file.path(analysis, "result.csv")), expected)
  }
  expect_length(unique(regmatches(archives, regexpr("[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9-]{8}", archives))), 1L)
  expect_length(list.files(
    "outputLocal/dataprocessor/.work/statistical-reports/staging",
    pattern = "[.]zip$"
  ), 1L)
  expect_false(file.exists(file.path(global, "batch_errors.csv")))
  extracted <- "failed-archive"
  utils::unzip(file.path(global, failed_archive), exdir = extracted)
  expect_setequal(list.files(extracted), c("README.txt", "run_summary.csv", "SHA256SUMS"))
  errors <- data.table::fread(file.path(extracted, "run_summary.csv"))
  expect_identical(errors$analysis, "Statistical_Reports")
  expect_identical(errors$requested_database, "ip_regular_cli")
  expect_identical(errors$status, "failed")
  expect_identical(errors$error_category, "analysis_failed")
  expect_identical(errors$exit_code, 1L)

  # Source validation happens per job. The healthy source and unrelated analysis still publish.
  unlink(c("outputLocal", "outputGlobal"), recursive = TRUE)
  writeLines(
    c("[sources]", 'regular = "bad"', "[sources.broad_consent]", 'DB_NAME = "ip_good"'),
    file.path(dirname(hooks_dir), DATAPROCESSOR_PROJECT_DATABASE_CONFIG)
  )
  expect_identical(processDataCommandLine("worker.R", "batch"), 1L)
  expect_length(list.files(global, pattern = "^database-quality-analysis-broad-consent_"), 1L)
  expect_length(list.files(global, pattern = "^cohort-description_"), 1L)
  failed_source <- list.files(global, pattern = "^database-quality-analysis-regular_", full.names = TRUE)
  expect_length(failed_source, 1L)
  utils::unzip(failed_source, exdir = extracted, overwrite = TRUE)
  expect_identical(data.table::fread(file.path(extracted, "run_summary.csv"))$status, "failed")

  # A single manual invocation does not parse the release TOML.
  writeLines("invalid TOML", file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml"))
  unlink(c("outputLocal", "outputGlobal"), recursive = TRUE)
  expect_identical(processDataCommandLine("worker.R", "statistical-reports"), 1L)
  expect_length(list.files(global), 1L)

  unlink(c("outputLocal", "outputGlobal"), recursive = TRUE)
  # Create real destination collisions while retaining the worker's recoverable files.
  args <- c("database-quality-analysis", "database-source=broad_consent")
  for (artifact in c("report.zip", "console.log")) {
    unlink(c("outputLocal", "outputGlobal"), recursive = TRUE)
    writeLines(c(
      'job <- Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_JOB")',
      'root <- file.path("outputLocal", "dataprocessor")',
      'work <- file.path(root, ".work", job)',
      'dir.create(file.path(work, "staging"))',
      'writeLines("content", file.path(work, "result.csv"))',
      "setwd(work)",
      'utils::zip("staging/success.zip", "result.csv", flags = "-qT")',
      if (artifact == "report.zip") c(
        'dir.create("local")', 'file.copy("staging/success.zip", "local/report.zip")',
        'file.create("../../report.zip", file.path("../..", paste0(job, "-report.zip")))'
      ) else 'file.create(file.path("../../log", paste0(job, "-console.log")))'
    ), "worker.R")
    run <- function() suppressMessages(processDataCommandLine("worker.R", args))
    if (artifact == "report.zip") {
      expect_warning(expect_warning(result <- run(), "Could not move"), "remain in")
    } else {
      expect_warning(result <- run(), "remain in")
    }
    expect_true(file.exists(file.path(global, "success.zip")))
    expect_identical(result, 1L)
    archive <- list.files(global, pattern = "^Database_Quality_Analysis_", full.names = TRUE)
    expect_length(archive, 1L)
    utils::unzip(archive, exdir = extracted, overwrite = TRUE)
    summary <- data.table::fread(file.path(extracted, "run_summary.csv"))
    expect_identical(summary$requested_database, "ip_good")
    expect_identical(summary$error_category, if (artifact == "report.zip") "local_publish_failed" else "log_publish_failed")
    work <- file.path("outputLocal/dataprocessor/.work", args[1L])
    if (artifact == "report.zip") expect_identical(utils::unzip(file.path(work, "local", artifact), list = TRUE)$Name, "result.csv")
    else expect_true(file.exists(file.path(work, artifact)))
  }
})

test_that("batch configuration rejects unknown and repeated analyses before running", {
  config <- tempfile(fileext = ".toml")
  withr::defer(unlink(config))
  writeLines('analyses = ["statistical-reports", "missing"]', config)
  expect_error(readBatchAnalyses(config, "Statistical_Reports"), "distinct manual submodules")
  writeLines('analyses = ["statistical-reports", "statistical-reports"]', config)
  expect_error(readBatchAnalyses(config, "Statistical_Reports"), "distinct manual submodules")
})

test_that("a duplicate snapshot fails only the second source job", {
  project <- tempfile("paired")
  dir.create(project)
  withr::defer(unlink(project, recursive = TRUE))
  writeLines(
    c("[sources.regular]", 'DB_NAME = "ip_same"', "[sources.broad_consent]", 'DB_NAME = "ip_other"'),
    file.path(project, DATAPROCESSOR_PROJECT_DATABASE_CONFIG)
  )
  jobs <- manualSourceCommands(project, c("paired", "db-name=ip_same", "broad-consent-db-name=ip_same"))
  expect_null(attr(jobs[[1L]], "configuration_error"))
  expect_error(runBatchAnalysis("worker.R", jobs[[2L]], "paired-broad-consent", Sys.time(), Sys.time(), tempfile()), "distinct snapshot names")
})

test_that("DQA plans exactly the supplied sources, including when both are configured", {
  project <- tempfile("paired")
  dir.create(project)
  withr::defer(unlink(project, recursive = TRUE))
  config <- file.path(project, DATAPROCESSOR_PROJECT_DATABASE_CONFIG)
  set_sources <- function(regular, broad) {
    writeLines(c(
      "[sources.regular]", sprintf('DB_NAME = "%s"', regular),
      "[sources.broad_consent]", sprintf('DB_NAME = "%s"', broad)
    ), config)
  }
  set_sources("ip_regular", "ip_bc")
  expect_length(manualSourceCommands(project, "paired"), 2L)
  for (source in c("regular", "broad_consent")) {
    option <- if (source == "regular") "db-name=ip_one" else "broad-consent-db-name=ip_one"
    jobs <- manualSourceCommands(project, c("paired", option))
    expect_identical(unname(jobs), list(c("paired", paste0("database-source=", source), "db-name=ip_one")))
    set_sources(if (source == "regular") "ip_regular" else "", if (source == "broad_consent") "ip_bc" else "")
    expect_identical(unname(manualSourceCommands(project, "paired")), list(structure(c("paired", paste0("database-source=", source)), requested_database = if (source == "regular") "ip_regular" else "ip_bc")))
    set_sources("ip_regular", "ip_bc")
  }
})

test_that("invalid source sections produce isolated job errors", {
  project <- withr::local_tempdir()
  for (bad in list(c("[sources]", 'regular = "bad"'), c("[sources.regular]", "DB_NAME = 10"))) {
    writeLines(c(bad, "[sources.broad_consent]", 'DB_NAME = "ip_good"'), file.path(project, DATAPROCESSOR_PROJECT_DATABASE_CONFIG))
    jobs <- manualSourceCommands(project, "database-quality-analysis")
    expect_length(jobs, 2L)
    expect_match(attr(jobs[[1L]], "configuration_error"), "regular")
    expect_null(attr(jobs[[2L]], "configuration_error"))
    expect_identical(attr(jobs[[2L]], "requested_database"), "ip_good")
  }
})
