# Evaluate the real orchestration expressions without opening service connections.
loadToolchainExpressions <- function() {
  as.list(parse(testthat::test_path("..", "..", "..", "StartCDSToolChain.R")))
}

loadToolchainFunction <- function(name, env) {
  expressions <- Filter(function(expr) {
    is.call(expr) && identical(expr[[1]], as.name("<-")) &&
      identical(expr[[2]], as.name(name))
  }, loadToolchainExpressions())
  stopifnot(length(expressions) == 1L)
  eval(expressions[[1]], envir = env)
}

test_that("without REDCap skips frontend modules and preserves other module selection", {
  testthat::local_mocked_bindings(isErrorOccured = function() FALSE, .package = "etlutils")
  env <- new.env(parent = baseenv())
  env$without_redcap <- TRUE
  env$resetMemory <- function(...) NULL
  env$setDebugPathToConfigToml <- function(...) NULL
  should_start <- loadToolchainFunction("shouldStart", env)

  expect_false(should_start("db2frontend"))
  expect_true(should_start("cds2db"))
  expect_true(should_start("dataprocessor"))
  env$DEBUG_START_SINGLE_MODULE <- "cds2db"
  expect_false(should_start("dataprocessor"))
  rm("DEBUG_START_SINGLE_MODULE", envir = env)
  env$without_redcap <- FALSE
  expect_true(should_start("db2frontend"))
})

test_that("frontend configuration and frontend locks are skipped only without REDCap", {
  calls <- character()
  record <- function(name) function(...) calls <<- c(calls, name)
  testthat::local_mocked_bindings(
    initFrontend2DB = record("initFrontend2DB"),
    initDB2Frontend = record("initDB2Frontend"),
    resetLockFrontend2DB = record("resetLockFrontend2DB"),
    resetLockDB2Frontend = record("resetLockDB2Frontend"),
    .package = "db2frontend"
  )
  testthat::local_mocked_bindings(resetLock = record("cds2db"), .package = "cds2db")
  testthat::local_mocked_bindings(resetLock = record("dataprocessor"), .package = "dataprocessor")
  expressions <- loadToolchainExpressions()
  init <- Filter(function(expr) {
    is.call(expr) && identical(expr[[1]], as.name("if")) &&
      identical(expr[[2]], quote(!without_redcap)) &&
      "config_db2frontend" %in% all.names(expr)
  }, expressions)
  locks <- Filter(function(expr) {
    is.call(expr) && identical(expr[[1]], as.name("for"))
  }, expressions)
  expect_length(init, 1L)
  expect_length(locks, 1L)
  env <- new.env(parent = baseenv())
  env$resetMemory <- function(...) NULL
  env$args <- c("--withoutRedcap", "--resetLock")
  env$without_redcap <- TRUE
  expect_silent(eval(init[[1]], env))
  expect_message(eval(locks[[1]], env), "All locks resettet")
  expect_identical(calls, c("cds2db", "dataprocessor"))

  calls <- character()
  env$without_redcap <- FALSE
  env$args <- "--resetLock"
  eval(init[[1]], env)
  expect_message(eval(locks[[1]], env), "All locks resettet")
  expect_identical(calls, c(
    "initFrontend2DB", "initDB2Frontend", "cds2db", "dataprocessor",
    "resetLockFrontend2DB", "resetLockDB2Frontend"
  ))
})

test_that("toolchain runs retrieval and processing in order with optional synchronization", {
  calls <- character()
  record <- function(name) function(...) calls <<- c(calls, name)
  testthat::local_mocked_bindings(
    isErrorOccured = function() FALSE,
    extractVariablesListValues = function(...) character(),
    .package = "etlutils"
  )
  testthat::local_mocked_bindings(retrieve = record("retrieve"), .package = "cds2db")
  testthat::local_mocked_bindings(processData = record("processData"), .package = "dataprocessor")
  testthat::local_mocked_bindings(
    startFrontend2DB = record("startFrontend2DB"),
    startDB2Frontend = record("startDB2Frontend"),
    .package = "db2frontend"
  )
  env <- new.env(parent = baseenv())
  env$resetMemory <- function(...) NULL
  env$setDebugPathToConfigToml <- function(...) NULL
  env$shouldStart <- loadToolchainFunction("shouldStart", env)
  env$delete_db_and_redcap <- FALSE
  env$config_dataprocessor <- new.env()
  env$ignore_newer_db_version <- FALSE
  run_toolchain <- loadToolchainFunction("runToolchain", env)

  env$without_redcap <- TRUE
  run_toolchain()
  expect_identical(calls, c("retrieve", "processData"))
  calls <- character()
  env$without_redcap <- FALSE
  run_toolchain()
  expect_identical(calls, c("retrieve", "startFrontend2DB", "processData", "startDB2Frontend"))
})

test_that("the REDCap mode survives memory resets between modules", {
  protected <- NULL
  testthat::local_mocked_bindings(
    resetMemory = function(protected_objects) protected <<- protected_objects,
    .package = "etlutils"
  )
  env <- new.env(parent = baseenv())
  reset_memory <- loadToolchainFunction("resetMemory", env)
  reset_memory()
  expect_true("without_redcap" %in% protected)
})

test_that("initial data import accepts the REDCap flag alongside cache options", {
  expressions <- as.list(parse(testthat::test_path("..", "..", "..", "StartDataImport.R")))
  parser <- Filter(function(expr) {
    is.call(expr) && identical(expr[[1]], as.name("<-")) &&
      identical(expr[[2]], as.name("skipPreviousDataImport"))
  }, expressions)
  expect_length(parser, 1L)
  env <- new.env(parent = baseenv())
  env$commandArgs <- function(...) c("--withoutRedcap", "--skipPreviousRun")
  skip_previous <- eval(parser[[1]], env)
  expect_true(skip_previous())
  env$commandArgs <- function(...) "--withoutRedcap"
  expect_false(skip_previous())
})
