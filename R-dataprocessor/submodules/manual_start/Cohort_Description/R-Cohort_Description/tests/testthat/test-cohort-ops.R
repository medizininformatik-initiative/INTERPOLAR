test_that("OPS version resolution respects origin admission and outpatient treatment year", {
  origins <- data.table::data.table(
    enc_id = c("in", "out", "wrong"),
    enc_patient_ref = c("Patient/p", "Patient/p", "Patient/other"),
    enc_class_code = c("IMP", "AMB", "IMP"),
    enc_period_start = as.POSIXct("2023-12-31", tz = "UTC")
  )
  procedures <- data.table::data.table(
    proc_code_code = "8-016",
    proc_code_version = c("2025", NA, NA, NA, "bad", NA), proc_patient_ref = "Patient/p",
    proc_encounter_calculated_ref = paste0("Encounter/", c("in", "in", "out", "wrong", "in", "absent")),
    start_datetime = as.POSIXct("2024-01-02", tz = "UTC")
  )
  result <- prepareCohortOPS(procedures, origins, etlutils::loadOPSCatalogues(), "Europe/Berlin")
  expect_equal(result$ops_requested_year, c(2025L, 2023L, 2024L, NA, NA, NA))
  expect_equal(result$ops_year_source, c(
    "documented", "origin_admission", "procedure_date",
    "unresolved", "invalid_documented_version", "unresolved"
  ))
  expect_equal(result$ops_terminal, c(TRUE, TRUE, TRUE, NA, NA, NA))
})

test_that("OPS catalogue approximation is explicit and does not stop the analysis", {
  origins <- data.table::data.table(
    enc_id = character(), enc_patient_ref = character(),
    enc_class_code = character(), enc_period_start = as.POSIXct(character(), tz = "UTC")
  )
  procedures <- data.table::data.table(
    proc_code_code = "8-016",
    proc_code_version = c("2021", "2022", "2027", "2030"), proc_patient_ref = "Patient/p",
    proc_encounter_calculated_ref = NA_character_, start_datetime = as.POSIXct("2024-01-02", tz = "UTC")
  )
  expect_warning(
    result <- prepareCohortOPS(procedures, origins, etlutils::loadOPSCatalogues(), "UTC"),
    "4 OPS coding"
  )
  expect_equal(result$ops_catalogue_year, c(2023L, 2023L, 2026L, 2026L))
  expect_true(all(result$ops_year_approximated))
  expect_true(all(result$ops_terminal))
})

test_that("ICD and OPS presence distinguish absent codes, unassessable codes and unknown windows", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = c("absent", "unresolved", "mixed", "terminal", "no_cutoff", "no_end", "reversed", "malformed"),
    age = 50, hospital_start = time, hospital_end = time + c(rep(100, 5), NA, -1, 100),
    code_cutoff = time + c(50, 50, 50, 50, NA, 50, -1, 50)
  )
  diagnoses <- data.table::data.table(
    patient_id = c("unresolved", "mixed", "mixed", "terminal", "malformed"),
    start_datetime = time, code = c("E11.90", "E11.90", "E11", "E11.90", "?"),
    icd_terminal = c(NA, NA, FALSE, TRUE, FALSE)
  )
  procedures <- diagnoses[, .(
    patient_id,
    start_datetime = start_datetime + 50,
    proc_code_code = c("8-853", "8-853", "8-017", "8-017.1", "?"), ops_terminal = icd_terminal
  )]
  empty <- diagnoses[0, .(patient_id, start_datetime, code)]
  labs <- empty[, .(
    patient_id, start_datetime, code,
    relevant = logical(), unit_ok = logical(),
    numeric_ok = logical(), abnormal = logical(), normal = logical(), egfr = logical(), value_reference = numeric()
  )]
  result <- calculateCohortCodeFeatures(cases, diagnoses, empty, labs, procedures)
  expect_identical(result$m65, c(FALSE, NA, FALSE, TRUE, FALSE, NA, NA, NA))
  expect_identical(result$m293, c(FALSE, NA, FALSE, TRUE, NA, FALSE, NA, NA))
  expect_identical(result$m314, result$m293)
  for (field in c("m299", "m304", "m309", "m319")) {
    expect_identical(result[[field]], c(FALSE, NA, FALSE, FALSE, NA, FALSE, NA, NA))
  }
  expect_identical(result$m322, c(FALSE, TRUE, TRUE, FALSE, NA, FALSE, NA, FALSE))
  expect_identical(result$m324, c(FALSE, FALSE, TRUE, TRUE, NA, FALSE, NA, FALSE))
  expect_equal(result$m67, c(0, 0, 0, 1, 0, 0, 0, 0))

  specification <- readCohortTemplate()$specification[
    metric_row %in% c(65, 293, 299, 304, 309, 314, 319, 322, 324) & age_group == 0 & gender_group == 0
  ]
  cells <- calculateCohortCells(result, specification)
  expect_equal(cells[startsWith(address, "B"), value], c(rep(4, 7), 2, 2))
  expect_equal(cells[startsWith(address, "C"), value], c(rep(4, 7), 6, 6))
  expect_equal(cells[startsWith(address, "D"), value], c(1, 1, 0, 0, 0, 1, 0, 2, 2))
})
