test_that("operation timing uses the first completed MedA and first eligible operation in the same case", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  case_ids <- c("before", "same", "after", "no-operation", "no-meda", "undated", "wrong-case")
  cases <- data.table::data.table(
    patient_id = "p", case_id = case_ids, hospital_start = time, hospital_end = time + 100,
    ip_start = time + 30, ip_end = time + 100
  )
  analyses <- data.table::data.table(
    patient_id = "p", case_id = c(setdiff(case_ids, "no-meda"), "before", "before"),
    meda_id = paste0("m", 1:8), meda_dat = time + c(rep(20, 6), 40, 0),
    medikationsanalyse_complete = c(rep("Complete", 7), "Incomplete")
  )
  contacts <- cases[, .(patient_id, case_id, enc_period_start = ip_start, enc_period_end = ip_end)]
  validations <- data.table::data.table(
    outcome = character(), mrp_id = character(), patient_id = character(), meda_id = character()
  )
  cases <- calculateCohortMedAFeatures(cases, analyses, contacts, validations)
  operations <- data.table::data.table(
    patient_id = "p",
    proc_encounter_calculated_ref = paste0("Encounter/", c(
      "before", "before", "before", "before", "before", "before", "same", "after", "after",
      "no-operation", "no-meda", "undated", "undated", "other-case"
    )),
    proc_code_code = c(rep("5-450.3", 4), "5-981", "8-853", rep("5-450.3", 8)),
    proc_status = c(
      "completed", "not-done", "preparation", "entered-in-error", "completed", "completed",
      "stopped", "in-progress", "completed", "cancelled", "completed", "completed", "completed", "completed"
    ),
    start_datetime = time + c(30, 5, 6, 7, 8, 9, 20, 10, 30, 30, 30, 30, NA, 10)
  )
  result <- calculateCohortOperationTiming(cases, retainCohortProcedureEvents(operations))
  expect_identical(result$m359, c(TRUE, TRUE, FALSE, NA, NA, NA, NA))
  expect_true(result[case_id == "before"]$m328)
  expect_false(result[case_id == "before"]$m330)
  expect_false("first_meda_time" %in% names(result))
})
