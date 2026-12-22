test_that("database preparation feeds case features without per-row resource reads", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  encounters <- data.table::data.table(
    enc_id = c("ward", "case"), enc_patient_ref = "Patient/p",
    enc_main_encounter_calculated_ref = "Encounter/case", enc_period_start = time + c(86400, 0),
    enc_period_end = time + c(8, 10) * 86400, enc_class_code = "IMP",
    enc_hospitalization_dischargedisposition_system = NA_character_,
    enc_hospitalization_dischargedisposition_code = NA_character_
  )
  assignments <- data.table::data.table(
    patient_id = "p", encounter_id = "ward", ward_name = "A",
    input_datetime = time, pids_per_ward_id = 1L
  )
  prepared <- list(encounters = encounters, known_ip_contacts = linkCohortStationContacts(assignments, encounters))
  prepared$periods <- buildCohortPeriods(data.table::data.table(
    ward_name = "A", phase_a_start = time, phase_b_start = time + 60 * 86400, phase_b_end = time + 120 * 86400
  ), timezone = "UTC")
  testthat::local_mocked_bindings(
    loadExistingRecordIDsFromDB = function(...) data.table::data.table(pat_id = "p", record_id = "r"),
    .package = "dataprocessor"
  )
  testthat::local_mocked_bindings(
    getMedikationsanalyseFeData = function(...) data.table::data.table(
      record_id = "r", fall_meda_id = "hospital-number",
      meda_id = "m", meda_dat = time + 2 * 86400, medikationsanalyse_complete = "Complete", redcap_repeat_instance = 1L
    ),
    dbGetReadOnlyQuery = function(query, lock_id) {
      if (grepl("v_fall_fe_last_version", query)) return(data.table::data.table(
        record_id = "r",
        fall_meda_id = "hospital-number", case_id = "case"
      ))
      if (grepl("v_mrpdokumentation", query)) return(data.table::data.table(
        record_id = "r", meda_id = "m",
        mrp_id = "mrp", outcome = "Problem nicht gelöst"
      ))
      if (grepl("v_dp_mrp_calculations", query)) return(data.table::data.table(
        case_id = character(), meda_id = character(), ret_id = character(), dp_mrp_calculations_id = integer()
      ))
      if (grepl("v_retrolektive", query)) return(data.table::data.table(
        record_id = character(), meda_id = character(), ret_id = character(),
        ret_gewissheit1 = character(), ret_gewiss_grund1_abl = character(), ret_gewiss_grund1_abl_01 = character()
      ))
      stop("Unexpected query")
    }, .package = "etlutils"
  )
  # Automatic submodule functions are sourced by the standard manual workflow.
  # This isolated environment supplies their boundary results, without changing globals.
  environment <- new.env(parent = environment(loadCohortAnalysisData))
  calls <- character()
  short_start <- -5
  environment$getResourcesFromDB <- function(resource_name, ..., additional_conditions = NULL, status_exclusion = NULL) {
    calls <<- c(calls, resource_name)
    if (resource_name == "Patient") return(data.table::data.table(
      pat_id = "p",
      pat_birthdate = as.Date("1980-01-01"), pat_gender = "male",
      pat_deceaseddatetime = "2025-01"
    ))
    expect_setequal(status_exclusion, c("planned", "cancelled", "entered-in-error"))
    expect_setequal(additional_conditions, c(
      "enc_type_system = 'http://fhir.de/CodeSystem/Kontaktebene'",
      "enc_type_code = 'einrichtungskontakt'", "enc_class_code IN ('IMP', 'SS')"
    ))
    data.table::data.table(
      enc_id = c("old", "case", "future", "short"), enc_patient_ref = "Patient/p",
      enc_period_start = time + c(-100, 0, 100, short_start) * 86400,
      enc_period_end = time + c(-90, 10, 110, short_start + 1) * 86400, enc_class_code = c("IMP", "IMP", "IMP", "SS")
    )
  }
  environment$getConditionsFromDB <- function(...) data.table::data.table(
    con_patient_ref = "Patient/p",
    con_verificationstatus_code = "confirmed", con_code_code = "Z00.0", con_code_version = "2025",
    con_encounter_calculated_ref = "Encounter/case", start_datetime = time
  )
  environment$getMedicationRequestsFromDB <- function(..., status_exclusion) {
    expect_setequal(status_exclusion, c("draft", "cancelled", "entered-in-error"))
    data.table::data.table(medreq_patient_ref = character(), atc_code = character(), start_datetime = time[FALSE])
  }
  environment$getATCMedicationsFromDB <- function(...) NULL
  environment$appendATCColumns <- function(requests, ...) requests
  environment$getObservationsFromDB <- function(...) NULL
  environment$getLOINCMapping <- function(...) list(processed_content = NULL)
  environment$prepareCohortLaboratory <- function(...) data.table::data.table(
    patient_id = character(),
    start_datetime = time[FALSE], code = character(), relevant = logical(), unit_ok = logical(),
    numeric_ok = logical(), abnormal = logical(), normal = logical(), egfr = logical(), value_reference = numeric()
  )
  environment$loadCohortProcedureData <- function(...) list(procedures = data.table::data.table(
    patient_id = "p", proc_encounter_calculated_ref = "Encounter/case",
    start_datetime = time + 86400, proc_code_code = "5-450.3", proc_status = "completed",
    ops_terminal = TRUE, ops_year_approximated = FALSE, ops_catalogue_year = 2025L
  ))
  run <- loadCohortAnalysisData
  environment(run) <- environment
  result <- run(prepared, "UTC")
  expect_equal(calls, c("Patient", "Encounter"))
  expect_equal(nrow(result$cases), 1L)
  expect_equal(result$cases$m360, 1L)
  expect_false(result$cases$m373)
  expect_equal(result$cases$m339, 1L)
  expect_false(result$cases$m359)
  expect_equal(result$cases$code_cutoff, time + 2 * 86400)
  expect_true(result$cases$has_qualifying_manual_mrp)
  expect_equal(result$cases$m76, 0)
  expect_setequal(names(result$quality), c("check", "count"))

  # Moving the external short stay into the IP interval excludes the only patient.
  short_start <- 3
  prepared$diagnostic_dir <- withr::local_tempdir()
  environment$getConditionsFromDB <- function(...) stop("No clinical reads expected")
  result <- run(prepared, "UTC")
  expect_equal(nrow(result$cases), 0)
  expect_equal(result$quality[check == "overlap_excluded_patients", count], 1)
  expect_equal(result$quality[check == "overlap_excluded_fas1_cases", count], 1)
  expect_equal(result$quality[check == "cases_before_eligibility", count], 0)
  details <- data.table::fread(file.path(prepared$diagnostic_dir, "overlapping_hospital_cases.csv"))
  expect_setequal(details$case_id, c("case", "short"))
  expect_true(all(details$excluded_patient))
  expect_equal(sum(details$otherwise_fas1), 1)
})

test_that("cohort age uses the hospital admission date even if the first ward stay starts later", {
  midnight <- as.POSIXct("2026-03-01 00:00:00", tz = "Europe/Berlin")
  first <- data.table::data.table(
    patient_id = c("a", "b"), case_id = c("1", "2"), ward_name = "A",
    encounter_id = c("ward1", "ward2"), enc_period_start = midnight + 3600,
    enc_period_end = midnight + 86400, m364 = FALSE
  )
  hospital <- data.table::data.table(
    enc_id = first$case_id, enc_patient_ref = paste0("Patient/", first$patient_id),
    enc_period_start = midnight + c(-1, 0), enc_period_end = midnight + 86400,
    enc_hospitalization_dischargedisposition_system = NA_character_,
    enc_hospitalization_dischargedisposition_code = NA_character_
  )
  patients <- data.table::data.table(
    pat_id = first$patient_id, pat_birthdate = as.Date("2008-03-01"), pat_gender = "male",
    pat_deceaseddatetime = as.POSIXct(NA)
  )
  raw <- buildCohortCases(first, first, hospital, patients, "Europe/Berlin")
  expect_equal(raw$age, c(17L, 18L))
  hospital[, enc_age_at_admission := c(17L, 18L)]
  patients[, pat_birthdate := as.Date(NA)]
  snapshot <- buildCohortCases(first, first, hospital, patients, "Europe/Berlin")
  expect_equal(snapshot$age, raw$age)
})

test_that("a coded hospital death overrides an inconclusive month without duplicating cases", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  first <- data.table::data.table(
    patient_id = c("p", "q", "r"), case_id = c("a", "b", "c"), ward_name = "A",
    encounter_id = paste0("ward", 1:3), enc_period_start = time, enc_period_end = time + 86400,
    m364 = FALSE
  )
  encounters <- data.table::data.table(
    enc_id = c("a", "a", "b", "c", "ward3"), enc_patient_ref = paste0("Patient/", c("p", "p", "q", "r", "r")),
    enc_period_start = time, enc_period_end = time + c(NA, NA, 86400, 86400, 86400),
    enc_hospitalization_dischargedisposition_system = c(
      "http://fhir.de/CodeSystem/dkgev/EntlassungsgrundErsteUndZweiteStelle", NA,
      "http://terminology.hl7.org/CodeSystem/discharge-disposition", "other",
      "http://terminology.hl7.org/CodeSystem/discharge-disposition"
    ),
    enc_hospitalization_dischargedisposition_code = c("07", NA, "exp", "exp", "exp")
  )
  patients <- data.table::data.table(
    pat_id = c("p", "q", "r"), pat_birthdate = as.Date("1980-01-01"), pat_gender = "male",
    pat_deceaseddatetime = c("2025-01", NA, NA)
  )
  result <- buildCohortCases(first, first, encounters, patients, "UTC")
  expect_identical(result[order(case_id)]$m373, c(TRUE, TRUE, FALSE))
})

test_that("death dates and snapshot months respect hospital stay boundaries", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  expect_identical(classifyCohortHospitalDeaths(
    rep(time, 6), time + c(rep(86400, 5), NA),
    time + c(0, 86400, -1, 86401, NA, NA), "UTC"
  ), c(TRUE, TRUE, FALSE, FALSE, FALSE, FALSE))
  expect_identical(classifyCohortHospitalDeaths(
    rep(time, 6), time + c(86400, 31 * 86400, 86400, 86400, NA, 0),
    c("2025-01", "2025-01", "2024-12", "2025-02", "2025-01", "2025-01"), "UTC"
  ), c(FALSE, TRUE, FALSE, FALSE, FALSE, FALSE))
})
