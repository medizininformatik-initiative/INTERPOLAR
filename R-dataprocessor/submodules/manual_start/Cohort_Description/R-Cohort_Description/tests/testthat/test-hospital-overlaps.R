overlapFixture <- function(patient, start, end, source = "regular") {
  # Day zero is noon on the first day of CRS B.
  noon <- as.POSIXct("2026-03-01 12:00:00", tz = "UTC")
  wards <- data.table::data.table(
    ward_name = "A", phase_a_start = noon - 120 * 86400,
    phase_b_start = noon, phase_b_end = noon + 300 * 86400,
    ward_type = "internal", department = "0100"
  )
  cases <- data.table::data.table(
    patient_id = patient, case_id = letters[seq_along(start)], ward_name = "A",
    age = 50, gender = "male", hospital_start = noon + start * 86400,
    hospital_end = noon + end * 86400
  )
  cases[, `:=`(ip_start = hospital_start, ip_end = hospital_end)]
  history <- cases[, .(patient_id, enc_id = case_id, enc_period_start = hospital_start, enc_period_end = hospital_end)]
  list(
    cases = cases, history = history, periods = buildCohortPeriods(wards, source, "UTC"),
    timezone = "UTC", directory = NULL
  )
}

test_that("a confirmed overlap removes the whole patient, counting each case once across TRS and RES", {
  x <- overlapFixture(c("p", "p", "p", "q"), c(0, 3, 214, 0), c(4, 6, 220, 4), "broad_consent")
  x$history <- x$history[c(3, 2, 1, 2, 4)]
  x$directory <- withr::local_tempdir()
  result <- do.call(screenCohortOverlaps, x)
  expect_identical(result$cases$patient_id, "q")
  counts <- stats::setNames(result$quality$count, result$quality$check)
  expect_equal(counts[["patients_before_overlap_check"]], 2)
  expect_equal(counts[["cases_before_overlap_check"]], 4)
  expect_equal(counts[["overlap_excluded_patients"]], 1)
  expect_equal(counts[["overlap_direct_cases"]], 2)
  expect_equal(counts[["overlap_additional_cases"]], 1)
  expect_equal(counts[["overlap_unassessable_cases"]], 0)
  expect_equal(counts[["overlap_excluded_fas1_cases"]], 3)
  expect_equal(counts[["overlap_additional_fas1_cases"]], 1)
  path <- file.path(x$directory, "overlapping_hospital_cases.csv")
  details <- data.table::fread(path)
  expect_setequal(details$case_id, c("a", "b", "c"))
  expect_true(all(details$otherwise_fas1))
  expect_identical(details[case_id == "c", reason], "other_case_of_excluded_patient")
  x$cases[case_id == "c", age := 17]
  second <- do.call(screenCohortOverlaps, x)
  expect_equal(second$quality[check == "overlap_additional_fas1_cases", count], 0)
  x$history <- x$history[enc_id != "b"]
  do.call(screenCohortOverlaps, x)
  expect_equal(nrow(data.table::fread(path)), 0L)
})

test_that("nested stays, equal starts and chains are detected without counting pairs", {
  x <- overlapFixture("p", c(0, 0, 4, 6, 11, 20), c(10, 2, 5, 12, 14, 21))
  result <- do.call(screenCohortOverlaps, x)
  expect_equal(nrow(result$cases), 0)
  expect_equal(result$quality[check == "overlap_direct_cases", count], 5)
  expect_equal(result$quality[check == "overlap_additional_cases", count], 1)
  expect_equal(nrow(assignCohortPopulations(result$cases, x$periods, "UTC")), 0)
  spec <- readCohortTemplate()$specification[metric_row %in% c(6, 71, 365)]
  expect_equal(calculateCohortCells(result$cases, spec)["C6", on = "address", value], 0)
})

test_that("a concurrent non-IP inpatient stay matters only if it intersects an IP stay", {
  x <- overlapFixture("p", c(0, 3, 10, 11), c(2, 5, 16, 13))
  x$cases <- x$cases[1]
  x$directory <- withr::local_tempdir()
  expect_equal(nrow(do.call(screenCohortOverlaps, x)$cases), 1)
  x$history[enc_id == "b", enc_period_start := x$cases$hospital_end - 1]
  result <- do.call(screenCohortOverlaps, x)
  expect_equal(nrow(result$cases), 0)
  expect_equal(result$quality[check == "overlap_direct_cases", count], 1)
  details <- data.table::fread(file.path(x$directory, "overlapping_hospital_cases.csv"))
  expect_setequal(details$case_id, c("a", "b"))
  expect_equal(sum(details$ip_case), 1)
})

test_that("a pre-FAS overlap excludes even later eligible stays only in its own source", {
  x <- overlapFixture("p", c(-300, -299, 4), c(-297, -298, 8))
  result <- do.call(screenCohortOverlaps, x)
  expect_equal(nrow(result$cases), 0L)
  expect_equal(result$quality[check == "overlap_excluded_fas1_cases", count], 1)
  expect_equal(result$quality[check == "overlap_additional_fas1_cases", count], 1)
  other <- overlapFixture("p", 4, 8, "broad_consent")
  expect_equal(nrow(do.call(screenCohortOverlaps, other)$cases), 1L)
})

test_that("repeated codings and conflicting times for one ID never imply two admissions", {
  x <- overlapFixture("p", c(0, 10), c(5, 15))
  x$history <- x$history[c(1, 1, 2)]
  result <- do.call(screenCohortOverlaps, x)
  expect_equal(nrow(result$cases), 2)
  expect_equal(result$quality[check == "overlap_unassessable_cases", count], 0)
  x$history[2, enc_period_end := enc_period_end + 10 * 86400]
  result <- do.call(screenCohortOverlaps, x)
  expect_equal(nrow(result$cases), 2)
  expect_equal(result$quality[check == "overlap_unassessable_cases", count], 1)
})

test_that("missing, reversed and zero-length intervals cannot prove an overlap", {
  x <- overlapFixture("p", c(0, NA, 1, 2, 3), c(5, 4, NA, 1, 3))
  x$directory <- withr::local_tempdir()
  result <- do.call(screenCohortOverlaps, x)
  expect_equal(nrow(result$cases), 5)
  expect_equal(result$quality[check == "overlap_unassessable_cases", count], 4)
  details <- data.table::fread(file.path(x$directory, "overlapping_hospital_cases.csv"))
  expect_true(all(details$uncertain & !details$excluded_patient))
  expect_setequal(details$case_id, letters[2:5])
  x$history <- x$history[-1]
  expect_equal(nrow(do.call(screenCohortOverlaps, x)$cases), 5)
})

test_that("a lab at noon belongs to the new admission, with other cutoffs still inclusive", {
  x <- overlapFixture(c("p", "p", "q"), c(0, 2, 0), c(2, 5, 2))
  cases <- do.call(screenCohortOverlaps, x)$cases
  expect_identical(cases$lab_handover, c(TRUE, FALSE, FALSE))
  noon <- cases$hospital_end[1]
  cases[, code_cutoff := noon]
  obs <- data.table::data.table(
    patient_id = c("p", "q"), start_datetime = noon, code = "62238-1", relevant = TRUE,
    unit_ok = TRUE, numeric_ok = TRUE, abnormal = FALSE, normal = TRUE, egfr = TRUE, value_reference = 100
  )
  empty <- obs[0, .(patient_id, start_datetime, code, icd_terminal = logical(), proc_code_code = character(), ops_terminal = logical())]
  result <- calculateCohortCodeFeatures(cases, empty, empty, obs, empty)
  for (field in c("m162", "m174")) expect_identical(result[[field]], c(FALSE, TRUE, TRUE))
  for (field in c("m186", "m198")) expect_equal(result[[field]], c(0, 1, 1))
  obs[, start_datetime := noon - 1]
  expect_identical(calculateCohortCodeFeatures(cases, empty, empty, obs, empty)$m174, c(TRUE, FALSE, TRUE))
})
