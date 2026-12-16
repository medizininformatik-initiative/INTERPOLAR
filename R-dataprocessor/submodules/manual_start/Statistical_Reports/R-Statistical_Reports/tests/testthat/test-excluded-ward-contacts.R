test_that("historical ward contacts determine MedA assignment within the same case", {
  testthat::local_mocked_bindings(extractVariablesListValues = function(...) "B", .package = "etlutils")
  testthat::local_mocked_bindings(getWardStartsAndEnds = function() {
    tibble::tibble(ward_name = "B", ward_start = as.Date("2026-01-01"), ward_end = as.Date("2026-03-01"))
  })
  # Five patients per scenario so the regular patient threshold permits testing all counts.
  cases <- tibble::tibble(
    scenario = rep(c("only_B", "undated", "dated_B", "dated_A"), each = 5),
    record_id = paste0("r", seq_along(scenario)), pat_id = record_id,
    fall_fhir_main_enc_id = paste0("f", record_id), fall_id_cis = fall_fhir_main_enc_id,
    fall_station = "B", fall_aufn_dat = as.Date("2026-01-01"), fall_ent_dat = as.Date("2026-01-12"),
    patient_complete = "Complete", fall_complete = "Complete", processing_exclusion_reason = NA_character_,
    multiple_main_encounters_per_patient = FALSE, multiple_wards_per_main_encounter = FALSE,
    actual_fall_studienphase = "PhaseB", MDAT_wissenschaftlich_nutzen = TRUE
  )
  contacts <- cases |>
    dplyr::transmute(scenario, pat_id,
      main_enc_id = fall_fhir_main_enc_id, enc_id = paste0(pat_id, "-B"),
      enc_period_start = as.Date("2026-01-05"), curated_enc_period_end = fall_ent_dat,
      enc_type_code_Kontaktebene = "versorgungsstellenkontakt"
    )
  contacts <- dplyr::bind_rows(contacts, contacts |>
    dplyr::filter(scenario != "only_B") |>
    dplyr::mutate(enc_id = paste0(pat_id, "-A"), enc_period_start = as.Date("2026-01-01"), curated_enc_period_end = as.Date("2026-01-04")))
  # Only pids_per_ward knows that these cases also visited A.
  assignments <- dplyr::transmute(contacts, patient_id = pat_id, encounter_id = enc_id, ward_name = sub(".*-", "", enc_id))
  contacts <- addWardName(contacts, assignments)
  medas <- cases |>
    dplyr::transmute(
      record_id,
      fall_meda_id = fall_id_cis, meda_id = paste0(record_id, "-1"), meda_repeat_instance = 1L,
      meda_dat = dplyr::case_when(scenario == "dated_B" ~ as.Date("2026-01-06"), scenario == "dated_A" ~ as.Date("2026-01-02")),
      medikationsanalyse_complete = "Complete", meda_mrp_detekt = "Ja"
    )
  # An excluded ward in another case of the same patient does not trigger the date requirement.
  frontend_cases <- dplyr::bind_rows(cases, cases |>
    dplyr::filter(scenario == "only_B") |>
    dplyr::mutate(fall_fhir_main_enc_id = paste0(fall_fhir_main_enc_id, "-old"), fall_id_cis = fall_fhir_main_enc_id, fall_station = "A")) |>
    detectMultipleEntries("pat_id", fall_fhir_main_enc_id, "multiple_main_encounters_per_patient")
  ward_contacts <- frontend_cases |>
    restrictToDefinedWards() |>
    addVersorgungsstellenkontaktToFeData(contacts)
  history <- medaContactHistory(frontend_cases, contacts)
  linked <- addMedaData(ward_contacts, medas, history)
  assigned <- dplyr::filter(linked, !is.na(meda_id))
  expect_setequal(assigned$meda_id[assigned$fall_station %in% "B"], medas$meda_id[cases$scenario %in% c("only_B", "dated_B")])
  expect_setequal(assigned$meda_id[is.na(assigned$fall_station)], medas$meda_id[cases$scenario == "undated"])
  expect_false(any(medas$meda_id[cases$scenario == "dated_A"] %in% assigned$meda_id))

  # With only B visible in the case, even an old analysis date permits assignment to B.
  old_medas <- medas |>
    dplyr::filter(record_id %in% cases$record_id[cases$scenario == "only_B"]) |>
    dplyr::mutate(meda_dat = as.Date("2024-12-01"))
  old_links <- addMedaData(ward_contacts, old_medas, history)
  expect_setequal(old_links$meda_id[old_links$fall_station %in% "B" & !is.na(old_links$meda_id)], old_medas$meda_id)

  manual <- dplyr::transmute(medas, record_id,
    mrp_meda_id = meda_id, mrp_id = paste0("m", record_id),
    mrpdokumentation_validierung_complete = "Complete", mrp_pigrund___21 = "Checked", mrp_ip_klasse_01 = "Drug-Drug", mrp_ip_klasse = NA_character_,
    mrp_dokup_hand_emp_akz = "Intervention vorgeschlagen und umgesetzt"
  )
  retro <- dplyr::transmute(manual, record_id,
    ret_meda_id = mrp_meda_id, ret_mrp_zuordnung1 = mrp_id, ret_id = paste0("t", record_id),
    retrolektive_mrpbewertung_complete = "Complete", ret_ip_klasse_01 = "Drug-Drug", ret_gewissheit1 = "MRP bestätigt",
    ret_gewiss_grund1_abl = NA_character_, ret_gewiss_grund1_abl_01 = NA_character_, ret_gewiss_grund_abl_klin1_neg___1 = "Unchecked"
  )
  frontend <- linked |> addMRPDokuData(manual) |> addRetrolektiveMRPBewertungData(retro)
  for (variant in c("hospital_stay", "ward_stay", "first_contact")) {
    prepared <- if (variant == "hospital_stay") {
      prepareFeSummaryData(frontend, "2026-01-01", "2026-03-01", "hospital_stay", fall_aufn_dat)
    } else {
      prepareFeSummaryData(frontend, "2026-01-01", "2026-03-01", "ward_stay", first_enc_period_start_per_main_enc,
        first_ward_stay_and_meda_filter = variant == "first_contact"
      )
    }
    for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
      summary <- calculateFeSummary(prepared, groups)
      expect_identical(summary$ward_name, c("B", "Ward assignment unresolved", "Ward assignment and report inclusion unresolved", "all"))
      counts <- if (variant == "hospital_stay") c(10L, 5L, 0L, 15L) else c(10L, 0L, 5L, 10L)
      for (metric in c("medication_analyses", "medication_analyses_complete", "MRP", "algorithmic_MRP")) {
        expect_identical(summary[[metric]], counts, label = paste(variant, metric))
      }
    }
  }
})

test_that("overlap and missing contact boundaries cannot establish a unique dated match", {
  history <- tibble::tibble(
    record_id = "p", fall_id_cis = "case", fall_station = c("A", "B"), enc_id = c("a", "b"),
    enc_period_start = as.Date(c("2026-01-01", "2026-01-04")),
    curated_enc_period_end = as.Date(c("2026-01-05", "2026-01-12")),
    excluded = c(TRUE, FALSE), has_excluded_ward = TRUE, only_contact = FALSE
  )
  meda <- tibble::tibble(
    record_id = "p", fall_meda_id = "case", meda_id = "m",
    meda_dat = as.Date("2026-01-05"), medikationsanalyse_complete = "Complete"
  )
  for (end in list(history$curated_enc_period_end, as.Date(c(NA_character_, "2026-01-12")))) {
    decision <- classifyMedaContacts(meda, dplyr::mutate(history, curated_enc_period_end = end))
    expect_false(decision$excluded_meda)
    expect_true(decision$excluded_ward_possible)
    expect_identical(decision$enc_id, NA_character_)
  }
})
