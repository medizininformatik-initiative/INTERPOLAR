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
      format(start_date, "%Y-%m-%d %H:%M:%S", tz = "Europe/Berlin"),
      format(end_date, "%Y-%m-%d %H:%M:%S", tz = "Europe/Berlin")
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
    expect_identical(observed, paste(case$expected, "00:00:00"))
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

test_that("MRP SQL window uses complete local days and preserves explicit timestamps", {
  arguments <- character()
  study_day <- "2026-04-21"
  parser <- etlutils::initCommandLineArguments
  testthat::local_mocked_bindings(
    runLevel2 = function(message, process) force(process),
    initCommandLineArguments = function(...) parser(command_arguments = arguments),
    extractVariablesListValues = function(...) study_day,
    .package = "etlutils"
  )
  calculation_env <- new.env(parent = globalenv())
  calculation_env$GLOBAL_TIMEZONE <- "Europe/Berlin"
  sys.source(testthat::test_path(
    "..", "..", "..", "..", "..", "02_MRP_Calculation", "R-MRP_Calculation", "R",
    "01_Lib_MRP_Calculation.R"
  ), envir = calculation_env)
  window <- NULL
  calculation_env$getEncountersWithTimeRangeFromDB <- function(start_time, end_time) {
    window <<- format(c(start_time, end_time), "%Y-%m-%d %H:%M:%S", tz = "Europe/Berlin")
    stop("captured SQL window")
  }
  entry_env <- new.env(parent = globalenv())
  supplied <- NULL
  entry_env$mrpCheck <- function(start_date, end_date) {
    supplied <<- format(c(start_date, end_date), "%Y-%m-%d %H:%M:%S", tz = "Europe/Berlin")
    calculation_env$calculateMRPs(start_date, end_date)
  }
  entry_path <- testthat::test_path("..", "..", "..", "Start.R")
  # Include both daylight-saving transitions, where a local day is not 24 hours.
  for (study_day in c("2026-01-21", "2026-04-21", "2026-03-29", "2026-10-25")) {
    for (arguments in list(character(), c(
      paste0("start-date=", study_day), paste0("end-date=", study_day)
    ))) {
      expect_error(sys.source(entry_path, envir = entry_env), "captured SQL window")
      expect_identical(window, paste(study_day, c("00:00:00", "23:59:59")))
    }
  }
  arguments <- c("start-date=2026-04-21 10:30:00", "end-date=2026-04-22 11:45:00")
  expect_error(sys.source(entry_path, envir = entry_env), "captured SQL window")
  expect_identical(supplied, c("2026-04-21 10:30:00", "2026-04-22 11:45:00"))
})
