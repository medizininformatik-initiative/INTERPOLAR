test_that("first contact counts first eligible MedA and only MRPs of first completed MedA", {
  rows <- tibble::tibble(
    main_enc_id = "case", enc_id = c(rep("first", 6), "later"),
    enc_period_start = c(rep(1, 6), 5), curated_enc_period_end = c(rep(4, 6), 8), first_enc_period_start_per_main_enc = 1,
    meda_id = c("incomplete", "incomplete", "complete", "complete", "complete", "next", "later"),
    medikationsanalyse_complete = c(rep("Incomplete", 2), rep("Complete", 5)),
    meda_dat = c(1, 1, 2, 2, 2, 3, 5), meda_repeat_instance = c(7, 7, 5, 5, 5, 1, 9),
    meda_mrp_detekt = c("Ja", "Ja", "Nein", "Nein", "Nein", "Ja", "Ja"),
    mrp_id = letters[1:7], ret_id = paste0("ret", letters[1:7]),
    mrpdokumentation_validierung_complete = "Complete", retrolektive_mrpbewertung_complete = "Complete",
    eligible_for_algorithmic_MRP_calculation = TRUE
  )
  selected <- filterFullAnalysisSet1(rows)
  expect_identical(unique(stats::na.omit(selected$counted_meda_id)) |> as.character(), "incomplete")
  completed <- dplyr::filter(selected, medikationsanalyse_complete == "Complete")
  expect_identical(unique(completed$meda_id), "complete")
  expect_false(any(completed$meda_mrp_detekt == "Ja"))
  expect_setequal(stats::na.omit(selected$mrp_id), letters[3:5])
  expect_setequal(stats::na.omit(selected$ret_id), paste0("ret", letters[3:5]))

  # Use the same selection in the ward summary and the weekly summary.
  report_rows <- selected |>
    dplyr::mutate(
      pat_id = "p", ward_name = "A", calendar_week = "2026-W01", valid_for_counting = TRUE,
      ward_count_less_than_5 = FALSE, ward_week_count_less_than_5 = FALSE,
      overall_count_less_than_5 = FALSE, main_enc_any_processing_exclusion_fe = FALSE,
      sub_enc_any_processing_exclusion_fe = FALSE, sub_enc_all_processing_exclusion_fe = FALSE,
      main_enc_not_in_inclusion_criteria = FALSE, MDAT_wissenschaftlich_nutzen = TRUE,
      Kontraindikation = "Checked", mrp_ip_klasse_01 = "Drug-Drug", mrp_ip_klasse = NA_character_,
      mrp_dokup_hand_emp_akz = dplyr::if_else(mrp_id == "c", "Intervention vorgeschlagen und umgesetzt", NA_character_),
      ret_ip_klasse_01 = "Drug-Drug", ret_gewissheit1 = NA_character_, ret_gewiss_grund1_abl = NA_character_,
      ret_gewiss_grund1_abl_01 = NA_character_, ret_gewiss_grund_abl_klin1_neg___1 = NA_character_
    )
  for (groups in list("ward_name", c("ward_name", "calendar_week"))) {
    summary <- calculateFeSummary(report_rows, grouping_variables = groups)
    expect_identical(summary$ward_name, c("A", "Ward assignment unresolved", "Ward assignment and report inclusion unresolved", "all"))
    expect_equal(summary$medication_analyses, c(1L, 0L, 0L, 1L))
    expect_equal(summary$medication_analyses_complete, c(1L, 0L, 0L, 1L))
    expect_equal(summary$medication_analyses_complete_and_detected_MRP, c(0L, 0L, 0L, 0L))
    expect_equal(summary$MRP, c(3L, 0L, 0L, 3L))
    expect_equal(summary$MRP_resolved, c(1L, 0L, 0L, 1L))
    expect_equal(summary$algorithmic_MRP, c(3L, 0L, 0L, 3L))
  }

  outside <- rows |>
    dplyr::mutate(meda_dat = dplyr::if_else(meda_id == "complete", 0, meda_dat))
  shifted <- filterFullAnalysisSet1(outside)
  expect_identical(unique(shifted$meda_id[shifted$medikationsanalyse_complete == "Complete"]), "next")
  expect_equal(sum(shifted$medikationsanalyse_complete == "Complete" & shifted$meda_mrp_detekt == "Ja"), 1L)

  no_complete <- filterFullAnalysisSet1(rows[c(1, 2, 7), ])
  expect_true(all(is.na(no_complete$mrp_id)))
  expect_false(any(no_complete$sub_enc_any_completed_medication_analysis))
  expect_identical(unique(no_complete$counted_meda_id), "incomplete")
})

test_that("ambiguous analysis dates do not interrupt the report", {
  ids <- c("a", "b")
  expect_identical(firstDatedAnalysis(ids, c(1, 1), c(5, 2), c(TRUE, TRUE)), "b")
  expect_warning(value <- firstDatedAnalysis(ids, c(1, 1), c(NA, 2), c(TRUE, TRUE)), "omitted")
  expect_identical(value, NA_character_)
  expect_warning(value <- firstDatedAnalysis(ids, c(1, 1), c(2, 2), c(TRUE, TRUE)), "omitted")
  expect_identical(value, NA_character_)
})
