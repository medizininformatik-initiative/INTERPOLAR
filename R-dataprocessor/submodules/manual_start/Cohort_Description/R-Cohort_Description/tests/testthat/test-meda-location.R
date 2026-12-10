test_that("subsequent IP stays include returns to the same ward without double counting", {
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = "p", case_id = "c", hospital_start = time,
    hospital_end = time + 10 * 86400, ip_start = time + 86400,
    ip_end = time + 3 * 86400
  )
  analyses <- data.table::data.table(
    patient_id = "p", meda_id = letters[1:7],
    meda_dat = time + c(0, 1, 3, 4, 5, 6, 7) * 86400,
    medikationsanalyse_complete = "Complete"
  )
  contacts <- data.table::data.table(
    patient_id = "p", case_id = "c", ward_name = c("A", "A", "B", "B"),
    enc_period_start = time + c(1, 4, 6, 6) * 86400,
    enc_period_end = time + c(3, 5, 7, 7) * 86400
  )
  completed <- prepareCohortMedicationAnalyses(cases, analyses)$all_completed
  result <- classifyCohortMedicationAnalyses(completed, contacts)
  expect_equal(result$meda_location, c(
    "before_first_ip", "first_ip", "after_non_ip", "after_subsequent_ip",
    "after_non_ip", "after_subsequent_ip", "after_non_ip"
  ))
  expect_equal(nrow(result), nrow(completed))
  expect_false("meda_location" %in% names(completed))
  contacts$case_id <- "another-case"
  expect_false(any(classifyCohortMedicationAnalyses(completed, contacts)$meda_location ==
    "after_subsequent_ip"))
  expect_equal(nrow(classifyCohortMedicationAnalyses(completed[0], contacts)), 0L)
})


test_that("tied completed analyses use creation order rather than hashed IDs", {
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = "p", case_id = "c", hospital_start = time,
    hospital_end = time + 86400, ip_start = time, ip_end = time + 86400
  )
  analyses <- data.table::data.table(
    patient_id = "p", case_id = "c", meda_id = c("a", "z"),
    meda_dat = time, medikationsanalyse_complete = "Complete", redcap_repeat_instance = c(10L, 2L)
  )
  selected <- prepareCohortMedicationAnalyses(cases, analyses)
  expect_equal(selected$first_ip$meda_id, "z")
  expect_equal(selected$first_case$meda_id, "z")
  expect_equal(prepareCohortMedicationAnalyses(cases, analyses[2:1])$first_ip$meda_id, "z")
  analyses$case_id <- "parallel-case"
  expect_equal(nrow(prepareCohortMedicationAnalyses(cases, analyses)$all_completed), 0L)
})

test_that("a tied first MedA preserves agreement separately for each outcome", {
  fixture <- cohortFixture()
  cases <- fixture$cases
  time <- cases$ip_start[1]
  meds <- data.table::data.table(
    patient_id = c("p", "p", "q"), case_id = c("c", "c", "d"), meda_id = c("a", "b", "c"),
    meda_dat = time, medikationsanalyse_complete = "Complete", redcap_repeat_instance = c(NA, NA, 1L)
  )
  contacts <- cases[, .(patient_id, case_id, enc_period_start = ip_start, enc_period_end = ip_end)]
  manual <- meds[1, .(patient_id, meda_id, mrp_id = "m", outcome = "Problem nicht gelöst")]
  calculations <- data.table::data.table(case_id = "c", meda_id = c("a", "b", "b"), ret_id = letters[1:3], dp_mrp_calculations_id = 1:3)
  reviews <- meds[1:2, .(patient_id, meda_id,
    ret_id = meda_id, ret_gewissheit1 = c("MRP bestätigt", "other"),
    ret_gewiss_grund1_abl = "", ret_gewiss_grund1_abl_01 = ""
  )]
  directory <- withr::local_tempdir()
  evaluate <- function() calculateCohortMedAFeatures(
    cases, meds, contacts, manual,
    list(calculations = calculations, reviews = reviews), directory
  )
  out <- evaluate()
  expect_equal(out$first_meda_has_mrp, c(TRUE, FALSE, FALSE))
  expect_equal(out$first_meda_mrps, c(NA_integer_, 0L, 0L))
  expect_equal(out$m339, c(2L, 1L, 0L))
  expect_equal(out$code_cutoff[1], time)
  fas <- assignCohortPopulations(out, buildCohortPeriods(fixture$wards, "regular", "UTC"), "UTC")
  expect_true(all(fas[patient_id == "p", fas22 & fas4]))
  expect_true(all(fas[patient_id == "p", is.na(fas3) & is.na(fas42) & !fas41]))
  expect_setequal(data.table::fread(file.path(directory, "ambiguous_first_medas.csv"))$meda_id, c("a", "b"))
  spec <- readCohortTemplate()$specification[metric_row %in% c(366, 370)]
  cells <- calculateCohortCells(out, spec)
  expect_equal(cells[startsWith(address, "D"), value], c(1L, NA_integer_))
  calculations <- calculations[meda_id == "a"]
  meds[, redcap_repeat_instance := 1L]
  expect_true(is.na(evaluate()$first_meda_has_mrp[1]))
})
