test_that("the full cohort command checks both sources and runs one worker per source", {
  root <- tempfile("cohort-cli-")
  project <- file.path(root, "Cohort_Description")
  dir.create(project, recursive = TRUE)
  on.exit(unlink(root, recursive = TRUE))
  writeLines(c(
    "[sources.regular]", 'DB_NAME = "regular"',
    "[sources.broad_consent]", 'DB_NAME = "bc"'
  ), file.path(project, "database.toml"))
  assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
  dir.create(file.path(assets, "viewer"), recursive = TRUE)
  helper <- testthat::test_path("../../../submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata/select-cohort-template.R")
  expect_true(file.copy(helper, assets))
  workbook <- file.path(assets, "viewer", "v19.xlsx")
  file.create(workbook)
  selected <- character()
  calls <- character()
  failed_source <- ""
  preflight_fails <- FALSE
  archived_context <- NULL
  testthat::local_mocked_bindings(
    validateManualStartInvocation = function(...) project,
    init = function() list(),
    configureManualStartDatabase = function(config, args) {
      calls <<- c(calls, "preflight")
      if (preflight_fails) stop("Source not reachable")
      structure(
        list(DB_NAME = "ip_snap01_20260903_pseud"),
        sources = list(
          regular = list(DB_NAME = "ip_snap01_20260903_pseud"),
          broad_consent = list(DB_NAME = "ip_snap01_20260903_pseud_broad_consent")
        ),
        content_types = c(regular = "pseudonymized_snapshot", broad_consent = "pseudonymized_snapshot")
      )
    },
    runDataProcessorWorker = function(script_path, args, run_dir) {
      selected <<- c(selected, Sys.getenv("INTERPOLAR_COHORT_WORKBOOK"))
      file.create(file.path(assets, "viewer", "v20.xlsx"))
      expect_identical(run_dir, normalizePath(root))
      if (any(startsWith(args, "db-name="))) {
        expect_false(any(startsWith(args, "broad-consent-db-name=")))
        expected <- if ("database-source=regular" %in% args) "ip_snap01_20260903_pseud" else {
          "ip_snap01_20260903_pseud_broad_consent"
        }
        expect_identical(getManualStartDatabaseName(args), expected)
      }
      source <- tail(args, 1L)
      calls <<- c(calls, source)
      if (source == failed_source) 137L else 0L
    },
    loadManualSubmodule = function(project) hooks,
    processData = function(command_line_args) {
      calls <<- c(calls, "direct")
      0L
    }
  )
  testthat::local_mocked_bindings(
    getReleaseVersion = function() "2.2.2",
    dbCloseAllConnections = function() calls <<- c(calls, "close"),
    createDIRS = function(module_name) {
      expect_identical(module_name, "dataprocessor")
      calls <<- c(calls, "prepare")
      list(local_dir = root)
    },
    .package = "etlutils"
  )
  hooks <- new.env(parent = asNamespace("dataprocessor"))
  hooks$project <- project
  sys.source(testthat::test_path("../../../submodules/manual_start/Cohort_Description/manual/Run.R"), hooks)
  hooks$publish <- function(module_dirs, sources, output_context) {
    selected <<- c(selected, Sys.getenv("INTERPOLAR_COHORT_WORKBOOK"))
    expect_identical(sources, c("regular", "broad_consent"))
    calls <<- c(calls, "archive")
    archived_context <<- output_context
  }
  withr::local_envvar(c(INTERPOLAR_DATAPROCESSOR_BATCH_JOB = "cohort-description"))
  run <- function(...) processDataCommandLine("StartDataProcessor.R", c("cohort-description", ...))
  expect_equal(run(), 0L)
  expect_identical(selected, rep(normalizePath(workbook), 3L))
  expect_identical(calls[1:3], c("preflight", "close", "prepare"))
  expect_setequal(calls[4:5], c("database-source=regular", "database-source=broad_consent"))
  expect_identical(calls[6], "archive")
  expect_match(archived_context, "_snap01_20260903_pseud_snap01_20260903_pseud_broad_consent$")
  expect_equal(run("--force"), 0L)
  expect_match(archived_context, "_snap01_20260903_pseud_snap01_20260903_pseud_broad_consent$")
  expect_equal(run(
    "db-name=ip_snap01_20260903_pseud",
    "broad-consent-db-name=ip_snap01_20260903_pseud_broad_consent"
  ), 0L)
  failed_source <- calls[4]
  calls <- character()
  expect_equal(run(), 137L)
  expect_identical(calls, c("preflight", "close", "prepare", failed_source))
  calls <- character()
  expect_equal(run("database-source=regular"), 0L)
  expect_identical(calls, "direct")
  calls <- character()
  preflight_fails <- TRUE
  expect_error(run(), "Source not reachable")
  expect_identical(calls, c("preflight", "close"))
})

test_that("the worker uses a separate R process and preserves its exit code", {
  directory <- tempfile("cohort worker ")
  dir.create(directory)
  on.exit(unlink(directory, recursive = TRUE))
  script <- file.path(directory, "test worker.R")
  writeLines(c(
    "args <- commandArgs(trailingOnly = TRUE)",
    'stopifnot(identical(args[1], "two words"), Sys.getpid() != as.integer(args[2]))',
    'stopifnot(identical(Sys.getenv("INTERPOLAR_DATAPROCESSOR_RUN_DIR"), args[3]))',
    'quit(status = 19L, save = "no")'
  ), script)
  expect_equal(runDataProcessorWorker(
    script, c("two words", as.character(Sys.getpid()), directory), directory
  ), 19L)
})
