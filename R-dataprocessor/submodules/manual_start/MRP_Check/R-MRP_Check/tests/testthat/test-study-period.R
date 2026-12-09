test_that("MRP entry point uses study dates and allows independent CLI overrides", {
  arguments <- character()
  starts <- c("2025-03-01 10:00:00", "2025-01-01 12:00:00")
  ends <- c("2025-06-30 10:00:00", NA_character_, "2025-09-30 12:00:00")
  parser <- etlutils::initCommandLineArguments
  testthat::local_mocked_bindings(
    runLevel2 = function(message, process) force(process),
    initCommandLineArguments = function(...) parser(command_arguments = arguments),
    extractVariablesListValues = function(prefix, key) {
      expect_identical(prefix, "PHASES_WARD")
      if (key == "phase_a_start") starts else ends
    },
    .package = "etlutils"
  )
  observed <- NULL
  entry_env <- new.env(parent = globalenv())
  entry_env$mrpCheck <- function(start_date, end_date) {
    observed <<- c(
      as.character(as.Date(start_date, tz = "Europe/Berlin")),
      as.character(as.Date(end_date, tz = "Europe/Berlin"))
    )
  }
  entry_path <- testthat::test_path("..", "..", "..", "Start.R")
  cases <- list(
    list(args = character(), expected = c("2025-01-01", "2025-09-30")),
    list(args = "start-date=2025-02-01", expected = c("2025-02-01", "2025-09-30")),
    list(args = "end-date=2025-08-31", expected = c("2025-01-01", "2025-08-31")),
    list(
      args = c("start-date=2024-01-01", "end-date=2026-01-01"),
      expected = c("2024-01-01", "2026-01-01")
    )
  )
  for (case in cases) {
    arguments <- case$args
    sys.source(entry_path, envir = entry_env)
    expect_identical(observed, case$expected)
  }

  arguments <- c("start-date=2025-10-01", "end-date=2025-01-01")
  expect_error(sys.source(entry_path, envir = entry_env), "must be greater than")

  arguments <- character()
  ends <- NA_character_
  expect_error(sys.source(entry_path, envir = entry_env), "phase_b_end.*end-date")
  arguments <- "end-date=2025-08-31"
  expect_no_error(sys.source(entry_path, envir = entry_env))
  starts <- NA_character_
  expect_error(sys.source(entry_path, envir = entry_env), "phase_a_start.*start-date")
  arguments <- c("start-date=2025-01-01", "end-date=2025-08-31")
  expect_no_error(sys.source(entry_path, envir = entry_env))
})
