#' Calculate F1 Aggregates
#'
#' This function summarizes the prepared F1 dataset by computing counts of encounters and patients
#' grouped by ward and calendar week. It also computes overall totals across all wards and weeks.
#'
#' @param F1_prep A data frame or tibble as returned by `prepareF1data()`.
#' It must include the columns: `main_enc_id`, `fall_id_cis`, `pat_id`, `record_id`, `ward_name`,
#'                              `calendar_week` and `main_enc_any_processing_exclusion`.
#'
#' @return A tibble containing aggregated counts of F1-relevant metrics. The result includes:
#'   \item{`ward_name`}{Ward name or `"all"` for total counts.}
#'   \item{`calendar_week`}{Calendar week or `"all weeks"` for total counts.}
#'   \item{`F1_encounters`}{Number of distinct main encounters.}
#'   \item{`F1_encounters_also_in_fe`}{Number of main encounters matched in the front-end data
#'                                    (`fall_id_cis`).}
#'   \item{`F1_patients`}{Number of distinct patients.}
#'   \item{`F1_patients_also_in_fe`}{Number of patients matched in the front-end data (`record_id`).}
#'   \item{`F1_encounters_processing_exclusion`}{Number of encounters excluded due to processing
#'                                               criteria.}
#'
#' @details
#' The function excludes encounters marked by `main_enc_any_processing_exclusion` from counts.
#' The function performs two levels of aggregation:
#' \itemize{
#'   \item Grouped by `ward_name` and `calendar_week`.
#'   \item Total row for all and all calendar weeks.
#' }
#'
#' This helps in comparing study and front-end data coverage over time and location.
#'
#' @importFrom dplyr group_by summarise n_distinct bind_rows
#' @export
calculateF1 <- function(F1_prep) {
  F1_grouped_counts <- F1_prep |>
    dplyr::group_by(ward_name, calendar_week) |>
    dplyr::summarise(
      F1_patients = dplyr::n_distinct(
        pat_id[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_patients_also_in_fe = dplyr::n_distinct(
        record_id[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_encounters = dplyr::n_distinct(
        main_enc_id[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_encounters_also_in_fe = dplyr::n_distinct(
        fall_id_cis[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_encounters_processing_exclusion = dplyr::n_distinct(
        main_enc_id[main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      .groups = "drop"
    )

  F1_total_counts <- F1_prep |>
    dplyr::summarise(
      ward_name = "all",
      calendar_week = "all",
      F1_patients = dplyr::n_distinct(
        pat_id[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_patients_also_in_fe = dplyr::n_distinct(
        record_id[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_encounters = dplyr::n_distinct(
        main_enc_id[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_encounters_also_in_fe = dplyr::n_distinct(
        fall_id_cis[!main_enc_any_processing_exclusion],
        na.rm = TRUE
      ),
      F1_encounters_processing_exclusion = dplyr::n_distinct(
        main_enc_id[main_enc_any_processing_exclusion],
        na.rm = TRUE
      )
    )

  F1 <- dplyr::bind_rows(F1_grouped_counts, F1_total_counts)

  return(F1)
}

#------------------------------------------------------------------------------#
#' Calculate Front-End Summary Metrics
#'
#' Summarizes front-end medication analysis and MRP documentation statistics by ward
#' and for all wards combined. Provides counts for patients, encounters, medication analyses,
#' and various MRP outcomes.
#'
#' @param frontend_summary_data A data frame prepared by `prepareFeSummaryData()` containing
#'   deduplicated front-end data with patient, encounter, ward, MRP-level variables and the
#'   `main_enc_any_processing_exclusion_fe`.
#'
#' @param grouping_variables A character vector specifying the variables to group by.
#'
#' @return A data frame with summarized counts per `ward_name`, including a row for `"all"`.
#'   The columns include:
#'   - `patients`: Number of distinct patients
#'   - `patients_excluded_due_to_table_count_less_than_5`: Patients excluded from counting due to small group size`
#'   - `consent_MDAT_wissenschaftlich_nutzen`: Number of patients with consent
#'   - `encounters`: Number of distinct hospital stays
#'   - `encounters_processing_exclusion`: Encounters excluded due to processing criteria
#'   - `not_in_inclusion_criteria`: Encounters not meeting inclusion criteria
#'   - `encounters_with_completed_meda`: Encounters with at least one completed medication analysis
#'   - `medication_analyses`: Total medication analyses
#'   - `medication_analyses_complete`: Analyses marked "Complete"
#'   - `encounters_with_any_completed_mrp`: Encounters with at least one completed MRP documentation
#'   - `MRP`: Total MRP entries
#'   - `MRP_documentation_complete`: MRP documentation completed
#'   - `MRP_resolved`: MRPs marked as resolved with intervention implemented
#'   - `MRP_resolution_non_informative`: MRPs with documentation but no clear resolution
#'   - `contraindications`: MRPs flagged as contraindications
#'   - `MRP_drug_drug`: Drug-drug interactions
#'   - `MRP_drug_disease`: Drug-disease interactions
#'   - `MRP_drug_renal_insufficiency`: Drug interactions with renal insufficiency
#'   - `MRP_class_na`: MRPs with contraindications but no interaction class assigned
#'   - `contraindications_resolved`: Contraindications marked as resolved
#'   - `encounters_eligible_for_algorithmic_mrp`: Encounters eligible for algorithmic MRP calculation
#'   - `encounters_with_any_algorithmic_mrp`: Encounters with at least one algorithmically identified MRP
#'   - `encounters_with_non_confirmed_non_incorrect_data_items_mrp_and_consent`: Encounters with non-confirmed
#'      non-incorrect data items MRP and consent given
#'   - `algorithmic_MRP`: Total algorithmic MRPs
#'   - `algorithmic_MRP_drug_drug`: Algorithmic drug-drug interactions
#'   - `algorithmic_MRP_drug_disease`: Algorithmic drug-disease interactions
#'   - `algorithmic_MRP_drug_Niereninsuffizienz`: Algorithmic drug-renal insufficiency interactions
#'   - `retrolective_MRP_evaluation_complete`: Algorithmic MRPs with completed algorithmic retrolective evaluation
#'   - `algorithmic_MRP_new_and_clinical_relevant`: Algorithmic MRPs that are new and clinically relevant
#'      based on retrolective evaluation (algorithmic only)
#'   - `algorithmic_MRP_already_documented`: Algorithmic MRPs that were already documented by the ward pharmacist
#'   - `algorithmic_MRP_no_contraindication`: Algorithmic MRPs that were evaluated as not clinically
#'      relevant (no contraindication)
#'   - `algorithmic_MRP_incorrect_data_items`: Algorithmic MRPs that were evaluated as not clinically
#'      relevant due to incorrect data items
#'   - `algorithmic_MRP_unspecific_mrp_concept`: Algorithmic MRPs that were evaluated as not clinically
#'      relevant due to unspecific MRP concept
#'   - `algorithmic_MRP_clinically_irrelevant`: Algoithmic MRPs that were evaluated as not clinically
#'      relevant due to case-specific risk assessment
#'   - `algorithmic_MRP_always_clinically_irrelevant_on_ward`: Algoithmic MRPs that were evaluated as not clinically
#'      relevant for every case on this ward
#'   - `encounters_FAS2_1`: Encounters with a ward stay >= 7 days or < 7 days and a recorded medication analysis (only counted for FAS 1 filtered tables)
#'
#'
#' @details
#' - Summarization is grouped by `ward_name` derived from `ward_name`
#'  and `calendar_week` if available and given as input for grouping_variables.
#' - Uses `dplyr::n_distinct()` for robust unique counts
#' - Excludes encounters marked by `main_enc_any_processing_exclusion_fe` from counts
#' - Row records including less than 5 patients are flagged and excluded from counting to ensure data privacy,
#'  with the count of censored patients provided in the output.
#'
#' @importFrom dplyr group_by summarise bind_rows n_distinct rename across all_of any_of if_else
#' @export
calculateFeSummary <- function(frontend_summary_data, grouping_variables = c("ward_name"),
                               includeFAS2_1_counting = FALSE) {
  additional_label <- "Ward assignment and report inclusion unresolved"
  known <- frontend_summary_data
  candidates <- frontend_summary_data[0, ]
  if ("uncertain_period" %in% names(known) && any(known$uncertain_period)) {
    known <- frontend_summary_data |>
      dplyr::filter(!uncertain_period) |>
      setReportingThresholds()
    # Records already present in the report cannot raise the additional row's patient threshold.
    candidates <- frontend_summary_data |>
      dplyr::filter(uncertain_period, is.na(ward_name), is.na(enc_id)) |>
      dplyr::anti_join(dplyr::filter(known, valid_for_counting), by = c("pat_id", "main_enc_id", "meda_id", "mrp_id", "ret_id")) |>
      setReportingThresholds()
  }
  counts <- calculateFeCounts(known, grouping_variables, includeFAS2_1_counting)
  total <- dplyr::filter(counts, ward_name == "all")
  measures <- setdiff(names(counts), grouping_variables)
  if (nrow(candidates)) {
    # Compare IDs per measure across all confirmed wards and weeks before counting a candidate.
    confirmed_ids <- calculateFeCounts(known, grouping_variables, includeFAS2_1_counting, collect_ids = TRUE)
    candidate_ids <- calculateFeCounts(candidates, grouping_variables, includeFAS2_1_counting, collect_ids = TRUE)
    additional <- candidate_ids[grouping_variables]
    censored <- "patients_excluded_due_to_table_count_less_than_5"
    small_group <- lengths(candidate_ids$patients) < 5L
    for (measure in measures) {
      confirmed <- unlist(confirmed_ids[[measure]], use.names = FALSE)
      if (measure == censored) confirmed <- union(confirmed, unlist(confirmed_ids$patients, use.names = FALSE))
      additional[[measure]] <- vapply(candidate_ids[[measure]], function(ids) length(setdiff(ids, confirmed)), integer(1))
      if (measure != censored) additional[[measure]][small_group] <- 0L
    }
  } else {
    additional <- total |>
      dplyr::mutate(dplyr::across(dplyr::all_of(measures), ~0L), dplyr::across(dplyr::any_of("calendar_week"), ~NA_character_))
  }
  dplyr::bind_rows(
    dplyr::filter(counts, ward_name != "all"),
    dplyr::mutate(additional, ward_name = additional_label),
    total
  )
}

calculateFeCounts <- function(frontend_summary_data, grouping_variables, includeFAS2_1_counting, collect_ids = FALSE) {
  summariseIds <- if (collect_ids) function(x, na.rm) list(unique(x[!is.na(x)])) else dplyr::n_distinct
  # Unresolved forms from the same case can qualify for different reporting periods.
  if (anyNA(frontend_summary_data$ward_name)) {
    unresolved_forms <- frontend_summary_data |>
      dplyr::filter(is.na(ward_name)) |>
      dplyr::mutate(
        sub_enc_any_completed_medication_analysis = any(!is.na(meda_id) & medikationsanalyse_complete == "Complete", na.rm = TRUE),
        sub_enc_any_MRP = any(!is.na(mrp_id) & mrpdokumentation_validierung_complete == "Complete", na.rm = TRUE),
        sub_enc_any_algorithmic_MRP = any(!is.na(ret_id) & retrolektive_mrpbewertung_complete != "Unverified", na.rm = TRUE),
        eligible_for_algorithmic_MRP_calculation = eligible_for_algorithmic_MRP_calculation & sub_enc_any_completed_medication_analysis,
        .by = c(main_enc_id, dplyr::all_of(grouping_variables))
      )
    frontend_summary_data <- dplyr::bind_rows(dplyr::filter(frontend_summary_data, !is.na(ward_name)), unresolved_forms)
  }
  if (identical(grouping_variables, "ward_name")) {
    frontend_summary_data <- frontend_summary_data |>
      dplyr::mutate(table_count_less_than_5_patients = ward_count_less_than_5)
  } else if (identical(grouping_variables, c("ward_name", "calendar_week"))) {
    frontend_summary_data <- frontend_summary_data |>
      dplyr::mutate(table_count_less_than_5_patients = ward_week_count_less_than_5)
  } else {
    warning("Unsupported grouping variables for frontend summary calculation.
            Please use either 'ward_name' or c('ward_name', 'calendar_week').")
  }

  if (!"counted_meda_id" %in% names(frontend_summary_data)) {
    frontend_summary_data <- frontend_summary_data |>
      dplyr::mutate(counted_meda_id = meda_id)
  }
  frontend_summary_data <- frontend_summary_data |>
    dplyr::mutate(valid_for_table_counting = valid_for_counting &
      (!table_count_less_than_5_patients | collect_ids)) |>
    dplyr::mutate(valid_for_overall_counting = valid_for_counting &
      !overall_count_less_than_5) |>
    # restict to variables that are needed for counting
    dplyr::select(c(
      pat_id, main_enc_id, meda_id, counted_meda_id, mrp_id, ret_id,
      dplyr::all_of(grouping_variables),
      valid_for_table_counting, valid_for_overall_counting,
      main_enc_any_processing_exclusion_fe, sub_enc_any_processing_exclusion_fe,
      sub_enc_all_processing_exclusion_fe, main_enc_not_in_inclusion_criteria,
      table_count_less_than_5_patients, overall_count_less_than_5,
      sub_enc_any_completed_medication_analysis, sub_enc_any_MRP, sub_enc_any_algorithmic_MRP,
      medikationsanalyse_complete, meda_mrp_detekt, mrpdokumentation_validierung_complete,
      mrp_dokup_hand_emp_akz, Kontraindikation, mrp_ip_klasse_01, mrp_ip_klasse, retrolektive_mrpbewertung_complete,
      ret_ip_klasse_01, eligible_for_algorithmic_MRP_calculation, ret_gewissheit1, ret_gewiss_grund1_abl,
      ret_gewiss_grund1_abl_01,
      ret_gewiss_grund_abl_klin1_neg___1,
      MDAT_wissenschaftlich_nutzen
    ), dplyr::any_of("FAS2_1_inclusion")) |>
    dplyr::distinct()

  # make helpers for counting FAS2.1
  fas2_1_grouped_count_expr <- list()
  fas2_1_total_count_expr <- list()

  if (includeFAS2_1_counting && "FAS2_1_inclusion" %in% names(frontend_summary_data)) {
    fas2_1_grouped_count_expr <- rlang::exprs(
      encounters_FAS2_1 = summariseIds(
        main_enc_id[valid_for_table_counting & FAS2_1_inclusion],
        na.rm = TRUE
      )
    )

    fas2_1_total_count_expr <- rlang::exprs(
      encounters_FAS2_1 = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting & FAS2_1_inclusion],
        na.rm = TRUE
      )
    )
  }

  fe_grouped_counts <- frontend_summary_data |>
    dplyr::group_by(dplyr::across(dplyr::all_of(grouping_variables))) |>
    dplyr::summarise(
      patients = summariseIds(
        pat_id[valid_for_table_counting],
        na.rm = TRUE
      ),
      patients_excluded_due_to_table_count_less_than_5 = summariseIds(
        pat_id[table_count_less_than_5_patients],
        na.rm = TRUE
      ),
      consent_MDAT_wissenschaftlich_nutzen = summariseIds(
        pat_id[valid_for_table_counting & MDAT_wissenschaftlich_nutzen],
        na.rm = TRUE
      ),
      encounters = summariseIds(
        main_enc_id[valid_for_table_counting],
        na.rm = TRUE
      ),
      # grouped: exclusion if any main or sub encounter is excluded
      encounters_processing_exclusion = summariseIds(
        main_enc_id[main_enc_any_processing_exclusion_fe | sub_enc_any_processing_exclusion_fe],
        na.rm = TRUE
      ),
      not_in_inclusion_criteria = summariseIds(
        main_enc_id[main_enc_not_in_inclusion_criteria],
        na.rm = TRUE
      ),
      encounters_with_completed_meda = summariseIds(
        main_enc_id[valid_for_table_counting & sub_enc_any_completed_medication_analysis],
        na.rm = TRUE
      ),
      medication_analyses = summariseIds(
        counted_meda_id[valid_for_table_counting & medikationsanalyse_complete != "Unverified"],
        na.rm = TRUE
      ),
      medication_analyses_complete = summariseIds(
        dplyr::if_else(medikationsanalyse_complete == "Complete", meda_id, NA)[valid_for_table_counting],
        na.rm = TRUE
      ),
      medication_analyses_complete_and_detected_MRP = summariseIds(
        meda_id[valid_for_table_counting & medikationsanalyse_complete == "Complete" & meda_mrp_detekt == "Ja"],
        na.rm = TRUE
      ),
      encounters_with_any_completed_mrp = summariseIds(
        main_enc_id[valid_for_table_counting & sub_enc_any_MRP],
        na.rm = TRUE
      ),
      MRP = summariseIds(
        mrp_id[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_documentation_complete = summariseIds(
        dplyr::if_else(
          mrpdokumentation_validierung_complete == "Complete", mrp_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      MRP_resolved = summariseIds(
        dplyr::if_else(
          mrp_dokup_hand_emp_akz == "Intervention vorgeschlagen und umgesetzt", mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_resolution_non_informative = summariseIds(
        dplyr::if_else(is.na(mrp_dokup_hand_emp_akz) |
          mrp_dokup_hand_emp_akz %in% c(
            "Arzt / Pflege informiert",
            "Intervention vorgeschlagen, Umsetzung unbekannt"
          ),
        mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      contraindications = summariseIds(
        dplyr::if_else(
          Kontraindikation == "Checked", mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_drug_drug = summariseIds(
        dplyr::if_else(
          mrp_ip_klasse_01 == "Drug-Drug" | mrp_ip_klasse == "Drug - Drug" |
            mrp_ip_klasse == "Drug - Drug-Group", mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_drug_disease = summariseIds(
        dplyr::if_else(
          mrp_ip_klasse_01 == "Drug-Disease" | mrp_ip_klasse == "Drug - Disease", mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_drug_renal_insufficiency = summariseIds(
        dplyr::if_else(
          mrp_ip_klasse_01 == "Drug-Niereninsuffizienz" | mrp_ip_klasse == "Drug - Labor", mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_class_na = summariseIds(
        dplyr::if_else(
          Kontraindikation == "Checked" & is.na(mrp_ip_klasse_01) & is.na(mrp_ip_klasse), mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      contraindications_resolved = summariseIds(
        dplyr::if_else(
          Kontraindikation == "Checked" &
            mrp_dokup_hand_emp_akz == "Intervention vorgeschlagen und umgesetzt", mrp_id, NA
        )[valid_for_table_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      encounters_eligible_for_algorithmic_mrp = summariseIds(
        main_enc_id[valid_for_table_counting & eligible_for_algorithmic_MRP_calculation],
        na.rm = TRUE
      ),
      encounters_with_any_algorithmic_mrp = summariseIds(
        main_enc_id[valid_for_table_counting & sub_enc_any_algorithmic_MRP],
        na.rm = TRUE
      ),
      encounters_with_non_confirmed_non_incorrect_data_items_mrp_and_consent = summariseIds(
        main_enc_id[valid_for_table_counting & sub_enc_any_algorithmic_MRP &
          retrolektive_mrpbewertung_complete == "Complete" &
          ret_gewissheit1 == "MRP nicht bestätigt" &
          (ret_gewiss_grund1_abl != "MRP sachlich richtig, aber falsche Datengrundlage" |
            ret_gewiss_grund1_abl_01 != "MRP sachlich richtig, aber falsche Datengrundlage") &
          MDAT_wissenschaftlich_nutzen],
        na.rm = TRUE
      ),
      algorithmic_MRP = summariseIds(
        ret_id[valid_for_table_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      algorithmic_MRP_drug_drug = summariseIds(
        dplyr::if_else(
          ret_ip_klasse_01 == "Drug-Drug", ret_id, NA
        )[valid_for_table_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      algorithmic_MRP_drug_disease = summariseIds(
        dplyr::if_else(
          ret_ip_klasse_01 == "Drug-Disease", ret_id, NA
        )[valid_for_table_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      algorithmic_MRP_drug_renal_insufficiency = summariseIds(
        dplyr::if_else(
          ret_ip_klasse_01 == "Drug-Niereninsuffizienz", ret_id, NA
        )[valid_for_table_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      retrolective_MRP_evaluation_complete = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete", ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_new_and_clinical_relevant = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP bestätigt", ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_already_documented = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP bestätigt und von Stationsapotheker vorher identifiziert", ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_no_contraindication = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich falsch (keine Kontraindikation)" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich falsch (keine Kontraindikation)"), ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_incorrect_data_items = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich richtig, aber falsche Datengrundlage" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich richtig, aber falsche Datengrundlage"), ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_unspecific_mrp_concept = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            ret_gewiss_grund1_abl_01 == "MRP-Konzept zu unspezifisch", ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_clinically_irrelevant = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich richtig, aber klinisch nicht relevant" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich richtig, aber klinisch nicht relevant"), ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_always_clinically_irrelevant_on_ward = summariseIds(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich richtig, aber klinisch nicht relevant" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich richtig, aber klinisch nicht relevant") &
            ret_gewiss_grund_abl_klin1_neg___1 == "Checked", ret_id, NA
        )[valid_for_table_counting],
        na.rm = TRUE
      ),
      # count FAS2.1
      !!!fas2_1_grouped_count_expr,
      .groups = "drop"
    )

  if (collect_ids) return(fe_grouped_counts)

  fe_total_counts <- frontend_summary_data |>
    dplyr::summarise(
      dplyr::across(dplyr::any_of(grouping_variables), ~"all"),
      patients = dplyr::n_distinct(
        pat_id[valid_for_overall_counting],
        na.rm = TRUE
      ),
      patients_excluded_due_to_table_count_less_than_5 = dplyr::n_distinct(
        pat_id[overall_count_less_than_5],
        na.rm = TRUE
      ),
      consent_MDAT_wissenschaftlich_nutzen = dplyr::n_distinct(
        pat_id[valid_for_overall_counting & MDAT_wissenschaftlich_nutzen],
        na.rm = TRUE
      ),
      encounters = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting],
        na.rm = TRUE
      ),
      # total: exclusion only if any main or all sub encounters are excluded
      encounters_processing_exclusion = dplyr::n_distinct(
        main_enc_id[main_enc_any_processing_exclusion_fe | sub_enc_all_processing_exclusion_fe],
        na.rm = TRUE
      ),
      not_in_inclusion_criteria = dplyr::n_distinct(
        main_enc_id[main_enc_not_in_inclusion_criteria],
        na.rm = TRUE
      ),
      encounters_with_completed_meda = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting & sub_enc_any_completed_medication_analysis],
        na.rm = TRUE
      ),
      medication_analyses = dplyr::n_distinct(
        counted_meda_id[valid_for_overall_counting & medikationsanalyse_complete != "Unverified"],
        na.rm = TRUE
      ),
      medication_analyses_complete = dplyr::n_distinct(
        dplyr::if_else(
          medikationsanalyse_complete == "Complete", meda_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      medication_analyses_complete_and_detected_MRP = dplyr::n_distinct(
        meda_id[valid_for_overall_counting & medikationsanalyse_complete == "Complete" & meda_mrp_detekt == "Ja"],
        na.rm = TRUE
      ),
      encounters_with_any_completed_mrp = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting & sub_enc_any_MRP],
        na.rm = TRUE
      ),
      MRP = dplyr::n_distinct(
        mrp_id[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_documentation_complete = dplyr::n_distinct(
        dplyr::if_else(
          mrpdokumentation_validierung_complete == "Complete", mrp_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      MRP_resolved = dplyr::n_distinct(
        dplyr::if_else(
          mrp_dokup_hand_emp_akz == "Intervention vorgeschlagen und umgesetzt", mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_resolution_non_informative = dplyr::n_distinct(
        dplyr::if_else(is.na(mrp_dokup_hand_emp_akz) |
          mrp_dokup_hand_emp_akz %in% c(
            "Arzt / Pflege informiert",
            "Intervention vorgeschlagen, Umsetzung unbekannt"
          ),
        mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      contraindications = dplyr::n_distinct(
        dplyr::if_else(
          Kontraindikation == "Checked", mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_drug_drug = dplyr::n_distinct(
        dplyr::if_else(
          mrp_ip_klasse_01 == "Drug-Drug" | mrp_ip_klasse == "Drug - Drug"          |
            mrp_ip_klasse == "Drug - Drug-Group", mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_drug_disease = dplyr::n_distinct(
        dplyr::if_else(
          mrp_ip_klasse_01 == "Drug-Disease" | mrp_ip_klasse == "Drug - Disease", mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_drug_renal_insufficiency = dplyr::n_distinct(
        dplyr::if_else(
          mrp_ip_klasse_01 == "Drug-Niereninsuffizienz" | mrp_ip_klasse == "Drug - Labor", mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      MRP_class_na = dplyr::n_distinct(
        dplyr::if_else(
          Kontraindikation == "Checked" & is.na(mrp_ip_klasse_01) & is.na(mrp_ip_klasse), mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      contraindications_resolved = dplyr::n_distinct(
        dplyr::if_else(
          Kontraindikation == "Checked" &
            mrp_dokup_hand_emp_akz == "Intervention vorgeschlagen und umgesetzt", mrp_id, NA
        )[valid_for_overall_counting & mrpdokumentation_validierung_complete != "Unverified"],
        na.rm = TRUE
      ),
      encounters_eligible_for_algorithmic_mrp = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting & eligible_for_algorithmic_MRP_calculation],
        na.rm = TRUE
      ),
      encounters_with_any_algorithmic_mrp = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting & sub_enc_any_algorithmic_MRP],
        na.rm = TRUE
      ),
      encounters_with_non_confirmed_non_incorrect_data_items_mrp_and_consent = dplyr::n_distinct(
        main_enc_id[valid_for_overall_counting & sub_enc_any_algorithmic_MRP &
          retrolektive_mrpbewertung_complete == "Complete" &
          ret_gewissheit1 == "MRP nicht bestätigt" &
          (ret_gewiss_grund1_abl != "MRP sachlich richtig, aber falsche Datengrundlage" |
            ret_gewiss_grund1_abl_01 != "MRP sachlich richtig, aber falsche Datengrundlage") &
          MDAT_wissenschaftlich_nutzen],
        na.rm = TRUE
      ),
      algorithmic_MRP = dplyr::n_distinct(
        ret_id[valid_for_overall_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      algorithmic_MRP_drug_drug = dplyr::n_distinct(
        dplyr::if_else(
          ret_ip_klasse_01 == "Drug-Drug", ret_id, NA
        )[valid_for_overall_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      algorithmic_MRP_drug_disease = dplyr::n_distinct(
        dplyr::if_else(
          ret_ip_klasse_01 == "Drug-Disease", ret_id, NA
        )[valid_for_overall_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      algorithmic_MRP_drug_renal_insufficiency = dplyr::n_distinct(
        dplyr::if_else(
          ret_ip_klasse_01 == "Drug-Niereninsuffizienz", ret_id, NA
        )[valid_for_overall_counting & retrolektive_mrpbewertung_complete != "Unverified"],
        na.rm = TRUE
      ),
      retrolective_MRP_evaluation_complete = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete", ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_new_and_clinical_relevant = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP bestätigt", ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_already_documented = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP bestätigt und von Stationsapotheker vorher identifiziert", ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_no_contraindication = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich falsch (keine Kontraindikation)" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich falsch (keine Kontraindikation)"), ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_incorrect_data_items = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich richtig, aber falsche Datengrundlage" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich richtig, aber falsche Datengrundlage"), ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_unspecific_mrp_concept = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            ret_gewiss_grund1_abl_01 == "MRP-Konzept zu unspezifisch", ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_clinically_irrelevant = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich richtig, aber klinisch nicht relevant" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich richtig, aber klinisch nicht relevant"), ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      algorithmic_MRP_always_clinically_irrelevant_on_ward = dplyr::n_distinct(
        dplyr::if_else(
          retrolektive_mrpbewertung_complete == "Complete" &
            ret_gewissheit1 == "MRP nicht bestätigt" &
            (ret_gewiss_grund1_abl == "MRP sachlich richtig, aber klinisch nicht relevant" |
              ret_gewiss_grund1_abl_01 == "MRP sachlich richtig, aber klinisch nicht relevant") &
            ret_gewiss_grund_abl_klin1_neg___1 == "Checked", ret_id, NA
        )[valid_for_overall_counting],
        na.rm = TRUE
      ),
      !!!fas2_1_total_count_expr
    )

  unresolved_label <- "Ward assignment unresolved"
  unresolved_counts <- dplyr::filter(fe_grouped_counts, is.na(ward_name))
  if (nrow(unresolved_counts) == 0L) {
    unresolved_counts <- fe_total_counts |>
      dplyr::mutate(
        dplyr::across(-dplyr::all_of(grouping_variables), ~0L),
        dplyr::across(dplyr::any_of("calendar_week"), ~NA_character_)
      )
  }
  frontend_summary <- dplyr::bind_rows(
    dplyr::filter(fe_grouped_counts, !is.na(ward_name)),
    dplyr::mutate(unresolved_counts, ward_name = unresolved_label),
    fe_total_counts
  )

  return(frontend_summary)
}

#------------------------------------------------------------------------------#

#' Add Front-End Summary Statistics to F1 Report
#'
#' Enriches the F1 statistical report with front-end documentation metrics
#' (e.g., medication analyses, MRP documentation) aggregated at the ward level.
#'
#' @param F1 A data frame containing the initial F1 report with patient and encounter-level metrics.
#' Typically produced by `calculateF1()`.
#' @param statistical_report_data_F1_with_fe A data frame containing individual-level data
#' enriched with front-end variables (from `addFeDataToF1data()`).
#'
#' @return A data frame that merges F1-level statistics with aggregated
#' front-end documentation summaries per ward and calendar week.
#'
#' @details
#' This function works in two steps:
#' \enumerate{
#'   \item Aggregates front-end documentation metrics using `calculateFeSummary()`.
#'   \item Merges the result into the existing F1 table via a left join, matching on:
#'     \itemize{
#'       \item `ward_name`
#'       \item `F1_patients` (from F1) = `patients` (from FE summary)
#'       \item `F1_encounters` (from F1) = `encounters` (from FE summary)
#'     }
#' }
#'
#' This enables reporting on the extent and completeness of front-end data
#' for each ward's F1 population.
#'
#' @seealso [calculateFeSummary()], [calculateF1()], [addFeDataToF1data()]
#'
#' @importFrom dplyr left_join
#' @export
calculateFeAddOnToF1 <- function(F1, statistical_report_data_F1_with_fe) {
  report_with_fe_prep <- statistical_report_data_F1_with_fe |>
    calculateFeSummary(grouping_variables = c("ward_name", "calendar_week"))

  report_with_fe <- F1 |>
    dplyr::left_join(
      report_with_fe_prep,
      by = c(
        "ward_name",
        "calendar_week",
        "F1_patients" = "patients",
        "F1_encounters" = "encounters"
      )
    )
  return(report_with_fe)
}


# TODO: calculate F2 counts ------------------------------------------------------------
calculateF2 <- function(F2_prep) {
  return(F2)
}
