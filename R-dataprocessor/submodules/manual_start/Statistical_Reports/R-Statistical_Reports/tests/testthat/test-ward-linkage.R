test_that("MRP references never broadcast to other wards for the same record", {
  ward_rows <- tibble::tibble(
    record_id = "p1",
    meda_id = c(NA_character_, "meda1"),
    fall_fhir_main_enc_id = c("case1", "case2"),
    enc_id = c("enc1", "enc2"),
    fall_station = c("A", "B"),
    multiple_medas_per_patient = FALSE,
    processing_exclusion_reason = NA_character_
  )
  source <- tibble::tibble(
    record_id = "p1",
    mrp_meda_id = c("meda1", "missing", NA_character_),
    mrp_id = c("linked", "unmatched", "no-reference")
  )
  result <- addMRPDokuData(ward_rows, source)
  linked <- dplyr::filter(result, mrp_id == "linked")
  unresolved <- dplyr::filter(result, mrp_id %in% c("unmatched", "no-reference"))

  expect_identical(linked$fall_station, "B")
  expect_setequal(unresolved$mrp_id, c("unmatched", "no-reference"))
  expect_equal(nrow(unresolved), 2L)
  expect_true(all(is.na(unresolved$fall_station)))
  expect_true(all(grepl("linkage_issues", unresolved$processing_exclusion_reason)))
})

test_that("medication analyses require one distinct ward contact", {
  ward_rows <- tibble::tibble(
    record_id = "p1",
    pat_id = "patient1",
    fall_fhir_main_enc_id = "case1",
    fall_id_cis = "cis1",
    fall_station = c("A", "B"),
    enc_id = c("enc1", "enc2"),
    enc_period_start = as.POSIXct(c("2026-01-01", "2026-01-02"), tz = "UTC"),
    curated_enc_period_end = as.POSIXct(c("2026-01-03", "2026-01-04"), tz = "UTC"),
    multiple_main_encounters_per_patient = FALSE,
    multiple_wards_per_main_encounter = TRUE,
    processing_exclusion_reason = NA_character_
  )
  medas <- tibble::tibble(
    record_id = "p1",
    fall_meda_id = "cis1",
    meda_id = c("unique", "overlap", "unmatched"),
    meda_dat = as.POSIXct(c(
      "2026-01-01 12:00:00", "2026-01-02 12:00:00",
      "2026-01-05 12:00:00"
    ), format = "%Y-%m-%d %H:%M:%S", tz = "UTC")
  )
  result <- addMedaData(ward_rows, medas)
  linked <- dplyr::filter(result, meda_id == "unique")
  ambiguous <- dplyr::filter(result, meda_id == "overlap")
  unmatched <- dplyr::filter(result, meda_id == "unmatched")

  expect_identical(linked$fall_station, "A")
  expect_identical(ambiguous$fall_station, NA_character_)
  expect_identical(ambiguous$fall_fhir_main_enc_id, "case1")
  expect_identical(unmatched$pat_id, "patient1")
  mrps <- tibble::tibble(record_id = "p1", mrp_meda_id = "overlap", mrp_id = "mrp1")
  evaluations <- tibble::tibble(record_id = "p1", ret_meda_id = "overlap", ret_mrp_zuordnung1 = "mrp1", ret_id = "ret1")
  evaluated <- result |>
    addMRPDokuData(mrps) |>
    addRetrolektiveMRPBewertungData(evaluations) |>
    dplyr::filter(ret_id == "ret1")
  expect_identical(evaluated$fall_fhir_main_enc_id, "case1")
  expect_identical(evaluated$fall_station, NA_character_)
  expect_identical(evaluated$mrp_id, "mrp1")
  expect_match(ambiguous$processing_exclusion_reason, "ambiguous_meda_ward_link")
  expect_identical(unmatched$fall_station, NA_character_)
  expect_match(unmatched$processing_exclusion_reason, "no_matching_ward_stay_period_information")
  expect_setequal(result$enc_id, c("enc1", "enc2", NA_character_))
})

test_that("retrospective evaluations retain unresolved and ambiguous references once", {
  ward_rows <- tibble::tibble(
    record_id = "p1",
    meda_id = c("meda1", "meda2", "meda2"),
    meda_dat = as.Date("2026-01-01"),
    mrp_id = c("mrp1", "mrp2", "mrp3"),
    fall_fhir_main_enc_id = "case1",
    enc_id = c("enc1", "enc1", "enc2"),
    fall_station = c("A", "A", "B"),
    processing_exclusion_reason = NA_character_
  )
  evaluations <- tibble::tibble(
    record_id = "p1",
    ret_id = c("exact", "fallback", "ambiguous", "unmatched"),
    ret_meda_id = c("meda1", "meda1", "meda2", "missing"),
    ret_mrp_zuordnung1 = c("mrp1", NA_character_, NA_character_, NA_character_)
  )
  result <- addRetrolektiveMRPBewertungData(ward_rows, evaluations)
  exact <- dplyr::filter(result, ret_id == "exact")
  fallback <- dplyr::filter(result, ret_id == "fallback")
  ambiguous <- dplyr::filter(result, ret_id == "ambiguous")
  unmatched <- dplyr::filter(result, ret_id == "unmatched")

  expect_identical(exact$fall_station, "A")
  expect_identical(fallback$fall_station, "A")
  expect_identical(ambiguous$fall_station, NA_character_)
  expect_match(ambiguous$processing_exclusion_reason, "ambiguous_ret_ward_link")
  expect_identical(unmatched$fall_station, NA_character_)
  expect_match(unmatched$processing_exclusion_reason, "unresolved_ret_meda_id")
  expect_setequal(stats::na.omit(result$mrp_id), ward_rows$mrp_id)
})

test_that("MRP links to distinct contacts on the same ward are flagged", {
  ward_rows <- tibble::tibble(
    record_id = "p1",
    meda_id = "meda1",
    fall_fhir_main_enc_id = "case1",
    enc_id = c("enc1", "enc2"),
    fall_station = "A",
    processing_exclusion_reason = NA_character_
  )
  source <- tibble::tibble(record_id = "p1", mrp_meda_id = "meda1", mrp_id = "mrp1")
  result <- addMRPDokuData(ward_rows, source)
  unresolved <- dplyr::filter(result, mrp_id == "mrp1")

  expect_identical(unresolved$fall_station, NA_character_)
  expect_match(unresolved$processing_exclusion_reason, "ambiguous_mrp_ward_link")
  expect_setequal(stats::na.omit(result$enc_id), ward_rows$enc_id)
})

test_that("ward filtering cannot turn a different case into a medication analysis match", {
  cases <- tibble::tibble(
    record_id = "p1",
    pat_id = "patient1",
    fall_fhir_main_enc_id = c("case1", "case2"),
    fall_id_cis = c("cis1", "cis2"),
    fall_station = c("A", "B"),
    enc_id = c("enc1", "enc2"),
    enc_period_start = as.Date("2026-01-01"),
    curated_enc_period_end = as.Date("2026-01-03"),
    multiple_wards_per_main_encounter = FALSE,
    processing_exclusion_reason = NA_character_
  )
  medas <- tibble::tibble(
    record_id = "p1",
    fall_meda_id = c("cis1", "cis2", NA_character_),
    meda_id = c("excluded", "included", "missing"),
    meda_dat = as.Date("2026-01-02")
  )
  mrps <- tibble::tibble(record_id = "p1", mrp_meda_id = "excluded", mrp_id = "mrp1")
  retained <- cases |>
    detectMultipleEntries(
      grouping_vars = "pat_id",
      variable_to_check = fall_fhir_main_enc_id,
      result_variable_name = "multiple_main_encounters_per_patient"
    ) |>
    dplyr::filter(fall_station == "B")
  result <- addMedaData(retained, medas) |>
    addMRPDokuData(mrps)

  expect_identical(dplyr::filter(result, meda_id == "included")$fall_station, "B")
  expect_identical(dplyr::filter(result, meda_id == "excluded")$fall_station, NA_character_)
  expect_identical(dplyr::filter(result, meda_id == "missing")$fall_station, NA_character_)
  expect_identical(dplyr::filter(result, mrp_id == "mrp1")$fall_station, NA_character_)

  expect_true(is.na(dplyr::filter(result, meda_id == "excluded")$fall_fhir_main_enc_id))

  # An explicit reference must still match when the patient had only one eligible case.
  for (multiple_wards in c(FALSE, TRUE)) {
    single_case <- retained |>
      dplyr::mutate(
        multiple_main_encounters_per_patient = FALSE,
        multiple_wards_per_main_encounter = multiple_wards
      )
    result <- addMedaData(single_case, medas)
    expect_identical(dplyr::filter(result, meda_id == "excluded")$fall_station, NA_character_)
    expect_identical(dplyr::filter(result, meda_id == "included")$fall_station, "B")
    expect_identical(dplyr::filter(result, meda_id == "missing")$fall_station, "B")
  }
})

test_that("ward restriction retains cases with an unknown ward and drops explicit exclusions", {
  testthat::local_mocked_bindings(extractVariablesListValues = function(...) "included", .package = "etlutils")
  cases <- tibble::tibble(
    fall_fhir_main_enc_id = c("in", "out", "missing", "blank", NA_character_),
    fall_station = c("included", "excluded", NA_character_, "", NA_character_)
  )
  expect_warning(retained <- restrictToDefinedWards(cases), "fall_station")
  expect_identical(retained$fall_fhir_main_enc_id, c("in", "missing", "blank"))
  expect_identical(retained$fall_station, c("included", NA_character_, NA_character_))
})

test_that("a MedA on repeated stays on one ward requires a unique contact period", {
  contacts <- tibble::tibble(
    fall_id_cis = "case", fall_fhir_main_enc_id = "case",
    fall_station = "B", enc_id = c("b1", "b2", "b3"),
    enc_period_start = as.Date(c("2026-05-01", "2026-05-08", "2026-05-10")),
    curated_enc_period_end = as.Date(c("2026-05-03", "2026-05-12", "2026-05-14")),
    multiple_main_encounters_per_patient = FALSE, multiple_wards_per_main_encounter = FALSE,
    processing_exclusion_reason = NA_character_
  )
  medas <- tibble::tibble(
    fall_meda_id = "case", medikationsanalyse_complete = "Complete",
    meda_id = c("first", "second", "gap", "overlap", "undated"), record_id = meda_id,
    meda_dat = as.Date(c("2026-05-02", "2026-05-09", "2026-05-06", "2026-05-10", NA))
  )
  # Each case has the same three stays and one analysis.
  contacts <- dplyr::cross_join(contacts, dplyr::distinct(medas, record_id)) |>
    dplyr::mutate(pat_id = record_id)
  testthat::local_mocked_bindings(extractVariablesListValues = function(...) "B", .package = "etlutils")
  history <- medaContactHistory(contacts, dplyr::mutate(
    contacts,
    main_enc_id = fall_fhir_main_enc_id, ward_name = fall_station,
    enc_type_code_Kontaktebene = "versorgungsstellenkontakt"
  ))
  result <- addMedaData(contacts, medas, history) |>
    dplyr::filter(!is.na(meda_id)) |>
    dplyr::arrange(meda_id)
  expect_identical(result$meda_id, c("first", "gap", "overlap", "second", "undated"))
  expect_identical(result$enc_id, c("b1", NA, NA, "b2", NA))
  expect_identical(result$fall_station, c("B", NA, NA, "B", NA))
  expect_true(all(result$fall_id_cis == "case"))

  # An unknown end on the first stay could also cover the date on the second stay.
  contacts$curated_enc_period_end[contacts$enc_id == "b1"] <- NA
  uncertain <- addMedaData(contacts, dplyr::filter(medas, meda_id == "second")) |>
    dplyr::filter(!is.na(meda_id))
  expect_identical(uncertain$enc_id, NA_character_)
  expect_identical(uncertain$fall_station, NA_character_)
})
