source(testthat::test_path("..", "..", "R", "00_help-functions.R"), local = TRUE)
source(testthat::test_path("..", "..", "R", "02_mergers_and_calculations.R"), local = TRUE)

test_that("a birthday during a hospital stay does not change eligibility on transfer", {
  rows <- tibble::tibble(
    enc_id = c("main", "ward"), main_enc_id = "main", enc_class_code = "IMP",
    enc_type_code_Kontaktebene = c("einrichtungskontakt", "versorgungsstellenkontakt"),
    enc_period_start = as.Date(c("2026-03-01", "2026-03-03")), enc_period_end = as.Date("2026-03-06"),
    pat_birthdate = as.Date("2008-03-02"), processing_exclusion_reason = NA_character_
  )
  ages <- function(data) {
    data |>
      addMainEncPeriodStart() |>
      calculateAge(age_at_admission = "main_enc_age_at_admission")
  }
  raw <- ages(rows)
  rows$enc_age_at_admission <- c(17L, 18L)
  rows$pat_birthdate <- as.Date(NA)
  snapshot <- ages(rows)
  expect_identical(snapshot$enc_age_at_admission, c(17L, 18L))
  expect_identical(snapshot$age_at_hospitalization, c(17L, 17L))
  expect_identical(raw$age_at_hospitalization, snapshot$age_at_hospitalization)
  expect_true(all(grepl("patient_underage", snapshot$processing_exclusion_reason)))
  expect_identical(raw$processing_exclusion_reason, snapshot$processing_exclusion_reason)
})

test_that("REDCap cases qualify from the local calendar day of their 18th birthday", {
  cases <- tibble::tibble(
    fall_aufn_dat = as.POSIXct("2026-03-01 00:00:00", tz = "Europe/Berlin") + c(-1, 0),
    pat_gebdat = as.Date("2008-03-01"), processing_exclusion_reason = NA_character_
  )
  result <- calculateAge(cases, fall_aufn_dat, pat_gebdat, "fall_age_at_admission")
  expect_identical(result$age_at_hospitalization, c(17L, 18L))
  expect_identical(is.na(result$processing_exclusion_reason), c(FALSE, TRUE))
})

test_that("main encounter IDs follow calculated references and remove duplicate rows", {
  encounters <- tibble::tibble(
    enc_id = c("main-1", "ward-1", "main-2", "ward-2", "ward-2"),
    enc_identifier_value = c(NA, "", "shared", "shared", "shared"),
    enc_partof_calculated_ref = "Encounter/wrong-parent",
    enc_main_encounter_calculated_ref = c(
      "Encounter/main-1", "Encounter/main-1", "Encounter/main-2",
      "Encounter/main-2", "Encounter/main-2"
    ),
    processing_exclusion_reason = NA_character_
  )
  expect_no_warning(result <- addMainEncId(encounters))
  expect_equal(result$main_enc_id, c("main-1", "main-1", "main-2", "main-2"))
  expect_identical(result[, names(encounters)], encounters[1:4, ])
  expect_false("main_enc_id_initial_try" %in% names(result))
  expect_identical(
    addMainEncId(dplyr::select(encounters, -enc_identifier_value, -enc_partof_calculated_ref))$main_enc_id,
    result$main_enc_id
  )
})

test_that("missing and invalid references are flagged without inferring a main encounter", {
  encounters <- tibble::tibble(
    enc_id = paste0("enc-", 1:7),
    enc_main_encounter_calculated_ref = c(NA, "", " ", "invalid", "Encounter/", "Patient/p1", "Encounter/main-1"),
    enc_identifier_value = "shared-case",
    enc_partof_calculated_ref = "Encounter/main-1",
    processing_exclusion_reason = "existing-reason"
  )
  invisible(capture.output(expect_warning(
    result <- addMainEncId(encounters), "Some encounters have no calculated main_enc_id"
  )))
  expect_true(all(is.na(result$main_enc_id[1:6])))
  expect_equal(result$main_enc_id[7], "main-1")
  expect_true(all(grepl("encounter_without_main_enc_id", result$processing_exclusion_reason[1:6])))
  expect_true(all(grepl("existing-reason", result$processing_exclusion_reason)))
  expect_equal(result$processing_exclusion_reason[7], "existing-reason")
  expect_equal(nrow(result), nrow(encounters))
  expect_equal(nrow(addMainEncId(encounters[0, ])), 0L)
})
