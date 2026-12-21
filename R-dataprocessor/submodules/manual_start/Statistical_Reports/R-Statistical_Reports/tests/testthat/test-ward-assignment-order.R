test_that("SQL assignment loading preserves all six active reporting summaries", {
  raw_assignments <- tibble::tibble(
    ward_name = c("B", "A", "B", "C", "A", "B", NA_character_, "A"),
    patient_id = c("p1", "p1", "p1", "p1", "p2", "p2", "p3", "p4"),
    encounter_id = c("e1", "e1", "e1", "e2", "e3", "e4", "e5", "e6")
  )
  encounters <- tibble::tibble(
    enc_id = paste0("e", 1:6),
    pat_id = c("p1", "p1", "p2", "p2", "p3", "p4"),
    main_enc_id = c("m1", "m1", "m2", "m2", "m3", "m4"),
    enc_period_start = as.POSIXct("2026-01-01", tz = "UTC") + c(0, 86400, 0, 0, 0, 0),
    enc_type_code_Kontaktebene = c(rep("versorgungsstellenkontakt", 5), "einrichtungskontakt"),
    curated_enc_period_end = as.POSIXct("2026-01-10", tz = "UTC"),
    enc_period_end = curated_enc_period_end,
    main_enc_period_start = as.POSIXct("2026-01-01", tz = "UTC"),
    enc_identifier_value = enc_id,
    record_id = pat_id,
    fall_id_cis = main_enc_id,
    age_at_hospitalization = 50,
    enc_status = "finished",
    processing_exclusion_reason = NA_character_
  )
  frontend <- tibble::tibble(
    pat_id = c("p1", "p1", "p1", "p2", "p2", "p3", "p4"),
    fall_fhir_main_enc_id = c("m1", "m1", "m1", "m2", "m2", "m3", "m4"),
    fall_station = c("A", "B", "C", "A", "B", "A", "A"),
    fall_aufn_dat = as.POSIXct("2026-01-01", tz = "UTC")
  )
  # Eight independent copies keep regular groups above the privacy threshold.
  expandFixture <- function(data, id_columns) {
    dplyr::bind_rows(lapply(seq_len(8L), function(i) {
      data |>
        dplyr::mutate(dplyr::across(dplyr::all_of(id_columns), ~ paste0(i, "-", .x)))
    }))
  }
  raw_assignments <- expandFixture(raw_assignments, c("patient_id", "encounter_id"))
  old_assignments <- raw_assignments |>
    dplyr::distinct() |>
    dplyr::arrange(patient_id, encounter_id)
  encounters <- expandFixture(encounters, c("enc_id", "pat_id", "main_enc_id"))
  frontend <- expandFixture(frontend, c("pat_id", "fall_fhir_main_enc_id")) |>
    dplyr::mutate(
      fall_ent_dat = as.POSIXct("2026-01-10", tz = "UTC"),
      patient_complete = "Complete", fall_complete = "Complete",
      actual_fall_studienphase = "PhaseB",
      processing_exclusion_reason = NA_character_,
      meda_dat = fall_aufn_dat, meda_repeat_instance = 1L,
      meda_id = paste0(pat_id, "-1"), medikationsanalyse_complete = "Incomplete",
      meda_mrp_detekt = "Ja", mrp_id = paste0(pat_id, "-mrp"),
      mrpdokumentation_validierung_complete = "Complete",
      mrp_pigrund___21 = "Checked", mrp_ip_klasse_01 = "Drug-Drug", mrp_ip_klasse = NA_character_,
      mrp_dokup_hand_emp_akz = "Intervention vorgeschlagen und umgesetzt",
      ret_id = paste0(pat_id, "-ret"), retrolektive_mrpbewertung_complete = "Complete",
      ret_ip_klasse_01 = "Drug-Disease", ret_gewissheit1 = "MRP nicht bestätigt",
      ret_gewiss_grund1_abl = NA_character_, ret_gewiss_grund1_abl_01 = NA_character_,
      ret_gewiss_grund_abl_klin1_neg___1 = "Unchecked",
      MDAT_wissenschaftlich_nutzen = TRUE
    ) |>
    dplyr::filter(fall_station != "C" | pat_id %in% paste0(1:3, "-p1")) |>
    dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
      pat_id == "1-p2", "fixture|main_encounter|data_issues", processing_exclusion_reason
    ))
  # A second MedA must be removed only by the first-stay/first-MedA variant.
  frontend <- dplyr::bind_rows(frontend, frontend |>
    dplyr::mutate(meda_id = paste0(pat_id, "-2"), meda_repeat_instance = 2L, medikationsanalyse_complete = "Complete"))
  # The same analysis ID with a different repeat instance still counts once.
  frontend <- dplyr::bind_rows(frontend, dplyr::mutate(dplyr::slice_head(frontend, n = 1), meda_repeat_instance = 99L))
  testthat::local_mocked_bindings(getWardStartsAndEnds = function() {
    data.frame(
      ward_name = c("A", "B", "C"),
      ward_start = as.Date(c("2025-12-01", "2026-01-02", "2025-12-01")), ward_end = as.Date("2026-03-01")
    )
  })
  canonical <- function(data) {
    data |>
      dplyr::ungroup() |>
      dplyr::arrange(dplyr::across(dplyr::everything()))
  }
  report <- function(assignments) {
    joined <- addWardName(encounters, assignments)
    linked <- addVersorgungsstellenkontaktToFeData(frontend, joined)
    hospital <- prepareFeSummaryData(
      linked, "2025-12-01", "2026-02-01",
      report_period_boundary = "hospital_stay",
      calendar_week_reference_date_col = fall_aufn_dat
    )
    ward <- prepareFeSummaryData(
      linked, "2025-12-01", "2026-02-01",
      report_period_boundary = "ward_stay",
      calendar_week_reference_date_col = first_enc_period_start_per_main_enc
    )
    expect_warning(first <- prepareFeSummaryData(
      linked, "2025-12-01", "2026-02-01",
      report_period_boundary = "ward_stay",
      calendar_week_reference_date_col = first_enc_period_start_per_main_enc,
      first_ward_stay_and_meda_filter = TRUE
    ), "Tied first INTERPOLAR contacts")
    lapply(list(
      linked = linked, hospital = hospital, ward = ward, first = first,
      hospital_summary = calculateFeSummary(hospital),
      hospital_weekly = calculateFeSummary(hospital, c("ward_name", "calendar_week")),
      ward_summary = calculateFeSummary(ward),
      ward_weekly = calculateFeSummary(ward, c("ward_name", "calendar_week")),
      first_summary = calculateFeSummary(first, includeFAS2_1_counting = TRUE),
      first_weekly = calculateFeSummary(first, c("ward_name", "calendar_week"), TRUE)
    ), canonical)
  }
  expected <- report(old_assignments)
  # Counts from before #1552, including each independently calculated overall row.
  for (table in c("hospital_summary", "hospital_weekly", "ward_summary", "ward_weekly")) {
    baseline <- utils::read.csv(testthat::test_path("fixtures", paste0(table, ".csv")))
    actual <- as.data.frame(expected[[table]])
    unresolved <- actual$ward_name %in% c("Ward assignment unresolved", "Ward assignment and report inclusion unresolved")
    expect_equal(sum(unresolved), 2L)
    expect_true(all(actual[unresolved, vapply(actual, is.numeric, logical(1))] == 0L))
    actual <- actual[!unresolved, ]
    rownames(actual) <- NULL
    expect_equal(actual[actual$ward_name != "all", ], baseline[baseline$ward_name != "all", ], label = table)
    expect_equal(actual[actual$ward_name == "all", ], baseline[baseline$ward_name == "all", ], label = paste(table, "All"))
  }
  expect_true(any(expected$hospital_summary$patients > 0))
  expect_true(any(expected$hospital$main_enc_any_processing_exclusion_fe))
  expect_true(all(expected$ward$ward_count_less_than_5[expected$ward$ward_name == "C"]))
  expect_equal(expected$ward_summary$patients[expected$ward_summary$ward_name == "C"], 0L)
  expect_false("C" %in% expected$first$ward_name)
  expect_true(any(grepl("-2$", expected$ward$meda_id)))
  expect_false(any(grepl("-2$", expected$first$counted_meda_id)))
  expect_true(any(expected$first_summary$encounters_FAS2_1 > 0))
  # Both contacts of case 2-m2 start on January 1, before ward B begins participation.
  tied_contacts <- dplyr::filter(expected$linked, fall_fhir_main_enc_id == "2-m2")
  expect_setequal(tied_contacts$enc_id, c("2-e3", "2-e4"))
  expect_equal(dplyr::n_distinct(tied_contacts$enc_period_start), 1L)
  retained <- dplyr::filter(expected$ward, main_enc_id == "2-m2")
  expect_identical(unique(retained$ward_name), "A")
  expect_true(any(!is.na(retained$meda_id)))
  selected <- dplyr::filter(expected$first, main_enc_id == "2-m2")
  expect_identical(unique(selected$ward_name), "A")
  expect_true(all(is.na(selected$counted_meda_id)))
  expect_false(any(selected$sub_enc_any_completed_medication_analysis))
  # Each case has two simultaneous candidate contacts and one unresolved analysis.
  cases <- expected$linked |>
    dplyr::filter(fall_station == "A", grepl("-p1$", pat_id)) |>
    dplyr::distinct(pat_id, .keep_all = TRUE) |>
    dplyr::mutate(
      fall_aufn_dat = as.POSIXct("2026-01-03", tz = "UTC"), enc_period_start = fall_aufn_dat,
      meda_dat = enc_period_start, processing_exclusion_reason = NA_character_, medikationsanalyse_complete = "Complete"
    )
  unresolved <- cases |>
    dplyr::mutate(
      enc_id = NA_character_, enc_period_start = as.POSIXct(NA_character_), curated_enc_period_end = enc_period_start,
      fall_station = NA_character_, meda_id = paste0(meda_id, "-u"), mrp_id = paste0(mrp_id, "-u"),
      ret_id = paste0(ret_id, "-u"), processing_exclusion_reason = "ambiguous_meda_ward_link|sub_encounter|linkage_issues"
    )
  both <- dplyr::bind_rows(cases, dplyr::mutate(cases, fall_station = "B", enc_id = paste0(enc_id, "-b")), unresolved)
  for (boundary in c("hospital_stay", "ward_stay")) {
    prepared <- prepareFeSummaryData(both, "2026-01-01", "2026-02-01", boundary, first_enc_period_start_per_main_enc)
    for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
      summary <- calculateFeSummary(prepared, groups)
      expect_identical(summary$ward_name, c("A", "B", "Ward assignment unresolved", "Ward assignment and report inclusion unresolved", "all"))
      expect_identical(summary$encounters, c(8L, 8L, 8L, 0L, 8L))
      for (metric in c("medication_analyses", "MRP", "algorithmic_MRP")) {
        expect_identical(summary[[metric]], c(8L, 8L, 8L, 0L, 16L))
      }
    }
  }
  expect_warning(
    first <- prepareFeSummaryData(both, "2026-01-01", "2026-02-01", "ward_stay", first_enc_period_start_per_main_enc, TRUE),
    "Tied first INTERPOLAR contacts"
  )
  for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
    summary <- calculateFeSummary(first, groups, includeFAS2_1_counting = TRUE)
    expect_identical(summary$encounters[summary$ward_name == "Ward assignment unresolved"], 8L)
    additional <- dplyr::filter(summary, ward_name == "Ward assignment and report inclusion unresolved")
    expect_identical(summary$medication_analyses[summary$ward_name == "Ward assignment unresolved"], 0L)
    expect_identical(additional$patients, 0L)
    expect_identical(additional$encounters, 0L)
    expect_identical(additional$medication_analyses, 8L)
    expect_identical(summary$medication_analyses[summary$ward_name == "all"], 0L)
  }
  # MRP records on incomplete analyses cannot contribute, even with tied first contacts.
  expect_warning(
    incomplete_first <- prepareFeSummaryData(
      dplyr::mutate(both, medikationsanalyse_complete = "Incomplete"),
      "2026-01-01", "2026-02-01", "ward_stay", first_enc_period_start_per_main_enc, TRUE
    ),
    "Tied first INTERPOLAR contacts"
  )
  for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
    summary <- calculateFeSummary(incomplete_first, groups, includeFAS2_1_counting = TRUE)
    for (metric in c("medication_analyses_complete", "MRP", "MRP_resolved", "algorithmic_MRP", "retrolective_MRP_evaluation_complete")) {
      expect_identical(summary[[metric]], rep(0L, nrow(summary)), label = metric)
    }
    possible <- calculateFeSummary(first, groups, includeFAS2_1_counting = TRUE)
    for (metric in c("MRP", "algorithmic_MRP")) {
      expect_identical(possible[[metric]][possible$ward_name == "Ward assignment and report inclusion unresolved"], 8L)
    }
  }
  # Hospital membership can be established by the discharge even when the admission week is unknown.
  no_week <- dplyr::mutate(unresolved, fall_aufn_dat = as.POSIXct(NA_character_))
  weekly <- prepareFeSummaryData(no_week, "2026-01-01", "2026-02-01", "hospital_stay", fall_aufn_dat) |>
    calculateFeSummary(c("ward_name", "calendar_week"))
  expect_identical(weekly$calendar_week, c("Unknown", NA_character_, "all"))
  expect_identical(weekly$medication_analyses, c(8L, 0L, 8L))
  undated_contacts <- prepareFeSummaryData(no_week, "2026-01-01", "2026-02-01", "ward_stay", first_enc_period_start_per_main_enc)
  unknown <- calculateFeSummary(undated_contacts)
  expect_identical(unknown$medication_analyses, c(0L, 8L, 0L))
  expect_identical(unknown$medication_analyses[unknown$ward_name == "all"], 0L)
  # A confirmed form in another week cannot reappear as an additional form.
  confirmed <- dplyr::mutate(
    undated_contacts,
    uncertain_period = FALSE, ward_name = "A", enc_id = paste0(pat_id, "-known"), calendar_week = "2026-W01"
  )
  candidates <- dplyr::mutate(undated_contacts, calendar_week = "Unknown")
  extra_form <- dplyr::mutate(candidates[1:5, ], meda_id = paste0(pat_id, "-additional"), mrp_id = meda_id)
  repeated <- dplyr::bind_rows(confirmed, candidates, extra_form, extra_form)
  for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
    summary <- calculateFeSummary(repeated, groups)
    extra <- dplyr::filter(summary, ward_name == "Ward assignment and report inclusion unresolved")
    expect_identical(extra$patients, 0L)
    expect_identical(extra$encounters, 0L)
    expect_identical(extra$medication_analyses, 5L)
    expect_identical(extra$MRP, 5L)
    expect_identical(extra$algorithmic_MRP, 0L)
    expect_identical(summary$medication_analyses[summary$ward_name == "all"], 8L)
  }
  # Already confirmed forms cannot lift four contributors above the row threshold.
  four_extra <- dplyr::bind_rows(confirmed, candidates, extra_form[1:4, ]) |>
    calculateFeSummary() |>
    dplyr::filter(ward_name == "Ward assignment and report inclusion unresolved")
  expect_identical(four_extra$medication_analyses, 0L)
  # Even without a ward label a uniquely identified contact cannot enter the additional row.
  identified <- dplyr::mutate(undated_contacts, enc_id = paste0(pat_id, "-contact"))
  for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
    summary <- calculateFeSummary(identified, groups)
    expect_true(all(summary$medication_analyses == 0L))
    small_uncertain <- calculateFeSummary(undated_contacts[1:4, ], groups)
    extra <- dplyr::filter(small_uncertain, ward_name == "Ward assignment and report inclusion unresolved")
    expect_identical(extra$patients_excluded_due_to_table_count_less_than_5, 4L)
    expect_identical(extra$medication_analyses, 0L)
    expect_false(anyNA(dplyr::select(small_uncertain, dplyr::where(is.numeric))))
  }
  # A small unresolved group follows the existing row threshold and contributes to the overall count.
  small <- dplyr::bind_rows(cases, unresolved[1:2, ]) |>
    prepareFeSummaryData("2026-01-01", "2026-02-01", "hospital_stay", fall_aufn_dat) |>
    calculateFeSummary()
  expect_identical(small$medication_analyses, c(8L, 0L, 0L, 10L))
  expect_identical(small$patients_excluded_due_to_table_count_less_than_5, c(0L, 2L, 0L, 0L))

  # Exercise tie order and different database collation without a site database.
  for (indices in list(seq_len(nrow(old_assignments)), rev(seq_len(nrow(old_assignments))))) {
    sql_assignments <- old_assignments[indices, ]
    testthat::local_mocked_bindings(
      dbGetReadOnlyQuery = function(query, lock_id) {
        expect_identical(query, paste(
          "SELECT DISTINCT ward_name, patient_id, encounter_id FROM v_pids_per_ward",
          "ORDER BY patient_id, encounter_id"
        ))
        sql_assignments
      },
      .package = "etlutils"
    )
    actual <- etlutils::getPidsPerWardData("report regression", "v_pids_per_ward")
    expect_equal(report(actual), expected)
  }
})
