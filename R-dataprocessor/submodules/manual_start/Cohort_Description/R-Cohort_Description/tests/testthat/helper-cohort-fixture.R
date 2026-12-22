cohortFixture <- function(stay_hours = NULL) {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = c("p", "q", "missing"), case_id = c("c", "d", "e"),
    ward_name = "A", age = c(40, 65, 30), gender = c("male", "female", NA_character_),
    hospital_start = time, hospital_end = time + 10 * 86400,
    ip_start = time + 86400, ip_end = time + 8 * 86400,
    m15 = 1, m17 = 2, m18 = 1, m43 = 10, m62 = 7, m360 = c(2L, 0L, 0L),
    m364 = c(TRUE, FALSE, NA), m373 = c(TRUE, FALSE, FALSE)
  )
  if (!is.null(stay_hours)) {
    cases[, hospital_end := ip_start + stay_hours * 3600]
    cases[, ip_end := hospital_end]
  }
  contacts <- data.table::data.table(
    patient_id = "p", case_id = "c",
    enc_period_start = time + c(1, 9) * 86400, enc_period_end = time + c(8, 10) * 86400
  )
  analyses <- data.table::data.table(
    patient_id = "p", meda_id = c("earlier-incomplete", "first", "later"),
    meda_dat = time + c(0, 2, 9) * 86400, medikationsanalyse_complete = c("Incomplete", "Complete", "Complete")
  )
  validations <- data.table::data.table(
    patient_id = "p", meda_id = "first", mrp_id = "manual",
    outcome = "Problem nicht gelöst"
  )
  cases <- calculateCohortMedAFeatures(cases, analyses, contacts, validations)
  diagnoses <- data.table::data.table(
    patient_id = c("p", "p", "q"),
    start_datetime = time + c(0, 10, 1) * 86400, code = c("E11.90", "E11.90", "Z00.0"), con_verificationstatus_code = "confirmed", icd_terminal = TRUE
  )
  medications <- data.table::data.table(
    patient_id = "p", start_datetime = time + c(1, 2, 3) * 86400,
    code = c("A10BA02", "A10BA02", "B01AC06")
  )
  observations <- data.table::data.table(
    patient_id = "p", start_datetime = time + c(1, 1, 8) * 86400,
    code = c("62238-1", "62238-1", "62238-1"), relevant = TRUE, unit_ok = TRUE,
    numeric_ok = TRUE, abnormal = c(TRUE, FALSE, FALSE), normal = c(FALSE, TRUE, TRUE),
    egfr = TRUE, value_reference = c(89, 130, 131)
  )
  if (!is.null(stay_hours)) {
    # A recorded result before early discharge still contributes to the whole stay.
    observations <- rbind(observations, data.table::copy(observations[1L])[, patient_id := "q"])
  }
  procedures <- data.table::data.table(
    patient_id = "p", start_datetime = time + c(1, 2, 3) * 86400,
    proc_code_code = c("8-017", "8-017.1", "8-853"), ops_terminal = c(FALSE, TRUE, FALSE)
  )
  cases <- calculateCohortOperationTiming(cases, data.table::data.table(
    patient_id = "p", proc_encounter_calculated_ref = "Encounter/c",
    proc_code_code = "5-450.3", proc_status = "completed", start_datetime = time + 2 * 86400
  ))
  list(
    cases = calculateCohortCodeFeatures(cases, diagnoses, medications, observations, procedures),
    wards = data.table::data.table(
      ward_name = "A", phase_a_start = time,
      phase_b_start = time + 60 * 86400, phase_b_end = time + 90 * 86400,
      ward_type = "internistic", department = "0100 Innere Medizin"
    )
  )
}
