#' Prepare F1 Dataset from Full Analysis Set 1 (FAS1)
#'
#' This function filters and prepares the F1 dataset from the Full Analysis Set 1 (FAS1) cohort.
#' It identifies the first qualifying INTERPOLAR ward (as defined for the pids_per_ward table)
#' contact per main encounter during the reporting period. It includes checks for data quality, such
#' as missing start dates or duplicate entries with identical start dates.
#'
#' @param full_analysis_set_1 A data frame or tibble representing the full_analysis_set_1 dataset.
#' It must include the following columns:
#'   `enc_id`, `main_enc_id`, `main_enc_period_start`, `enc_identifier_value`, `pat_id`,
#'   `record_id`, `fall_id_cis`, `enc_type_code_Kontaktebene`,
#'   `age_at_hospitalization`, `enc_period_start`, `calendar_week`, `enc_period_end`,
#'   `ward_name`, `studienphase`, `enc_status` and `processing_exclusion_reason`.
#' @param report_period_start A POSIXct date-time object representing the start of the reporting period.
#' @param report_period_end A POSIXct date-time object representing the end of the reporting period.
#'
#' @return A filtered tibble containing the earliest INTERPOLAR ward contact per main encounter
#' during the reporting period. Includes columns:
#'   \item{`pat_id`}{Patient ID}
#'   \item{`main_enc_id`}{Main encounter ID}
#'   \item{`enc_id`}{Sub-Encounter ID}
#'   \item{`record_id`}{Record ID of the patient in frontend}
#'   \item{`fall_id_cis`}{Case ID from clinical information system shown in frontend}
#'   \item{`calendar_week`}{Calendar week of admission to the first INTERPOLAR ward}
#'   \item{`ward_name`}{Name of the INTERPOLAR-ward}
#'   \item{`main_enc_any_processing_exclusion`}{Logical flag indicating if any processing exclusion
#'                                              reason exists for the main encounter}
#'
#' @details
#' \itemize{
#'   \item Rows with missing `ward_name` are excluded, since they either are not INTERPOLAR ward
#'         contacts or are not the lowest level of encounter (e.g. Versorgungsstellenkontakt)
#'   \item Checks are performed for missing `enc_period_start` values, since the admission to the
#'         INTERPOLAR ward must be defined
#'   \item If multiple entries exist for the same `main_enc_id` and `enc_period_start`, an error is
#'         thrown, since then, the admission date to the INTERPOLAR ward is not defined.
#'   \item The `selectMin()` function is assumed to select the first entry per `main_enc_id` based
#'         on the earliest `enc_period_start`.
#'   \item The data is limited to entries where `enc_period_start` falls within the specified
#'        reporting period.
#' }
#' Note: studienphase is not included in the output, as it is not used for the F1 report.
#'
#' @importFrom dplyr filter distinct select mutate across if_else
#' @importFrom data.table isoweek
#' @export
prepareF1data <- function(full_analysis_set_1, report_period_start, report_period_end) {
  F1_prep_raw <- full_analysis_set_1 |>
    dplyr::filter(!is.na(ward_name)) |> # only encounters with ward name (see addWardName)
    addCalendarWeek(reference_date_col = enc_period_start) |>
    dplyr::distinct(
      enc_id, main_enc_id, main_enc_period_start, enc_identifier_value, pat_id,
      record_id, fall_id_cis, enc_type_code_Kontaktebene, age_at_hospitalization, enc_period_start,
      calendar_week, enc_period_end, ward_name,
      # studienphase,
      enc_status, processing_exclusion_reason
    )

  if (anyNA(F1_prep_raw$enc_period_start)) {
    F1_prep_raw <- F1_prep_raw |>
      dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
        is.na(enc_period_start),
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "Missing_start_date_ward_contact",
          level = "main_encounter",
          type = "data_issues"
        ),
        processing_exclusion_reason
      ))
    print(F1_prep_raw |>
      dplyr::filter(is.na(enc_period_start)), width = 1000)
    warning("Starting day undefined for a INTERPOLAR-ward contact (NA start date).
            Please check the data.")
  }

  if (checkMultipleRows(F1_prep_raw, c("main_enc_id", "enc_period_start"))) {
    F1_prep_raw <- F1_prep_raw |>
      addMultipleRowsProcessingExclusionReason(
        c("main_enc_id", "enc_period_start"),
        "Multiple_rows_same_start_date_ward_contact"
      )
    warning("First INTERPOLAR-ward contact undefinded for a main encounter (multiple rows with same
             start date).Please check the data.")
  }
  F1_prep <- F1_prep_raw |>
    selectMin(
      grouping_variables = c("main_enc_id"),
      selection_variable = enc_period_start
    ) |>
    dplyr::filter(enc_period_start >= as.POSIXct(report_period_start)) |> # only admission to INTEROPLAR ward in reporting period
    dplyr::filter(enc_period_start < as.POSIXct(report_period_end)) |>
    dplyr::group_by(main_enc_id) |>
    dplyr::mutate(main_enc_any_processing_exclusion = any(!is.na(processing_exclusion_reason))) |>
    dplyr::ungroup() |>
    dplyr::distinct(
      pat_id, main_enc_id, enc_id, record_id, fall_id_cis, calendar_week, ward_name,
      main_enc_any_processing_exclusion
    ) |>
    dplyr::mutate(dplyr::across(c(ward_name, calendar_week), as.character))

  return(F1_prep)
}
#------------------------------------------------------------------------------#
#' Combine Wards for Analysis
#'
#' Replaces configured additional ward names with their corresponding
#' combined analysis ward names.
#'
#' The function searches for ward combination definitions in the global
#' environment, extracts the regular ward and associated additional wards,
#' and replaces matching `fall_station` values with the regular ward name.
#' This allows multiple wards to be grouped under a common analysis ward.
#'
#' @param frontend_table A data frame containing front-end data with a
#'   `fall_station` column containing ward names.
#'
#' @return A data frame containing the original data with updated
#'   `fall_station` values according to the configured ward combinations.
#'
#' @importFrom dplyr case_when
#' @importFrom dplyr mutate
#' @importFrom stringr str_detect
#' @importFrom stringr str_remove_all
#' @importFrom stringr str_split
#' @importFrom stringr str_split_i
#' @importFrom etlutils isDefinedAndNotEmpty
#'
#' @export
CombineWardsForAnalysis <- function(frontend_table) {
  combined_wards_definition <- ls(pattern = "^COMBINE_WARDS_FOR_ANALYSIS_", envir = .GlobalEnv)

  frontend_table_combined_wards <- frontend_table
  for (i in seq_along(combined_wards_definition)) {
    ward_definition_information <- combined_wards_definition[i]
    if (etlutils::isDefinedAndNotEmpty(ward_definition_information)) {
      ward_definition_information_i <- get(ward_definition_information, envir = .GlobalEnv)
      regular_ward <- ward_definition_information_i[stringr::str_detect(
        ward_definition_information_i,
        "regular_ward"
      )] |>
        stringr::str_split_i("'", 2)
      additional_wards <- ward_definition_information_i[stringr::str_detect(
        ward_definition_information_i,
        "additional_wards"
      )] |>
        stringr::str_split_i("=", 2) |>
        stringr::str_remove_all(" '") |>
        stringr::str_remove_all("' ") |>
        stringr::str_remove_all("'") |>
        stringr::str_split(",") |>
        unlist()

      frontend_table_combined_wards <- frontend_table_combined_wards |>
        dplyr::mutate(fall_station = dplyr::case_when(
          fall_station %in% additional_wards ~ regular_ward,
          TRUE ~ fall_station
        ))
    }
  }
  return(frontend_table_combined_wards)
}

#------------------------------------------------------------------------------#
# Check all plausible contacts before attributing an unresolved item to a reporting period.
# Candidate wards are used only for the period check, never as the item's reporting ward.
resolveReportingPeriod <- function(data, report_period_start, report_period_end, report_period_boundary) {
  unresolved <- data |>
    dplyr::filter(is.na(ward_name), !is.na(main_enc_id), !is.na(pat_id), !main_enc_not_in_inclusion_criteria)
  assigned <- dplyr::filter(data, !is.na(ward_name))
  assigned <- dplyr::mutate(assigned, unresolved_in_period = FALSE, uncertain_period = FALSE, possible_first_contact = FALSE, all_contacts_first = FALSE)
  if (!nrow(unresolved)) return(assigned)

  if (!"excluded_ward_possible" %in% names(unresolved)) unresolved$excluded_ward_possible <- FALSE
  contacts <- assigned |>
    dplyr::distinct(pat_id, main_enc_id, ward_name, ward_start, ward_end, enc_id, enc_period_start, curated_enc_period_end)
  unresolved_keys <- unresolved |>
    dplyr::select(
      pat_id, main_enc_id, meda_dat, fall_aufn_dat, fall_ent_dat, first_enc_period_start_per_main_enc,
      enc_id, enc_period_start, curated_enc_period_end, excluded_ward_possible
    ) |>
    dplyr::distinct() |>
    dplyr::mutate(unresolved_row = dplyr::row_number())
  unresolved <- dplyr::left_join(unresolved, unresolved_keys, by = setdiff(names(unresolved_keys), "unresolved_row"))
  candidates <- dplyr::bind_rows(
    unresolved_keys |>
      dplyr::filter(is.na(enc_period_start)) |>
      dplyr::select(-enc_id, -enc_period_start, -curated_enc_period_end) |>
      dplyr::left_join(contacts, by = c("pat_id", "main_enc_id"), relationship = "many-to-many"),
    dplyr::filter(unresolved_keys, !is.na(enc_period_start))
  )
  # With no known ward, membership must hold for every possible participation window.
  candidates <- dplyr::bind_rows(
    dplyr::filter(candidates, !is.na(ward_name)),
    candidates |>
      dplyr::filter(is.na(ward_name)) |>
      dplyr::select(-ward_name, -ward_start, -ward_end) |>
      dplyr::cross_join(getWardStartsAndEnds())
  ) |>
    dplyr::mutate(
      period_start = pmax(as.POSIXct(ward_start), as.POSIXct(report_period_start)),
      period_end = pmin(as.POSIXct(ward_end), as.POSIXct(report_period_end)),
      hospital_in_period = period_start < period_end &
        (is.na(fall_ent_dat) | fall_ent_dat >= period_start) &
        dplyr::coalesce(fall_aufn_dat < period_end, fall_ent_dat < period_end),
      contact_matches = dplyr::between(meda_dat, enc_period_start, curated_enc_period_end)
    )
  if (report_period_boundary == "ward_stay") {
    candidates <- candidates |>
      dplyr::filter(is.na(meda_dat) | is.na(contact_matches) | contact_matches) |>
      dplyr::mutate(
        in_period = enc_period_start >= period_start & enc_period_start < period_end,
        in_period = dplyr::if_else(excluded_ward_possible %in% TRUE & in_period %in% TRUE, NA, in_period)
      )
  } else {
    candidates <- dplyr::mutate(candidates, in_period = hospital_in_period)
  }
  membership <- candidates |>
    dplyr::summarise(
      unresolved_in_period = all(in_period %in% TRUE),
      uncertain_period = !unresolved_in_period & any(in_period %in% TRUE | (is.na(in_period) & hospital_in_period %in% TRUE)),
      possible_first_contact = any(is.na(enc_period_start) | enc_period_start == first_enc_period_start_per_main_enc, na.rm = TRUE),
      all_contacts_first = all(!is.na(enc_period_start) & enc_period_start == first_enc_period_start_per_main_enc) %in% TRUE,
      # An excluded ward can still be the target even when only one included contact remains.
      contact_id = if (!any(excluded_ward_possible %in% TRUE) && dplyr::n_distinct(enc_id) == 1L) dplyr::first(enc_id) else NA_character_,
      contact_start = if (dplyr::n_distinct(enc_period_start) == 1L) dplyr::first(enc_period_start) else enc_period_start[NA_integer_],
      contact_end = if (dplyr::n_distinct(curated_enc_period_end) == 1L) dplyr::first(curated_enc_period_end) else curated_enc_period_end[NA_integer_],
      .by = unresolved_row
    )
  unresolved <- unresolved |>
    dplyr::inner_join(membership, by = "unresolved_row") |>
    dplyr::mutate(
      enc_id = dplyr::coalesce(enc_id, contact_id),
      enc_period_start = dplyr::coalesce(enc_period_start, contact_start),
      curated_enc_period_end = dplyr::coalesce(curated_enc_period_end, contact_end),
      ward_stay_period = as.numeric(difftime(curated_enc_period_end, enc_period_start, units = "days"))
    ) |>
    dplyr::select(-unresolved_row, -contact_id, -contact_start, -contact_end)
  dplyr::bind_rows(assigned, unresolved)
}

#' Prepare Front-End Summary Data for a Reporting Period
#'
#' Enriches front-end data with summary variables and restricts the
#' resulting data to a specified reporting period and boundary.
#'
#' The function combines ward information, determines the first encounter
#' period start per main encounter, adds a calendar week, and derives flags
#' for verification status, processing exclusions, medication analyses, MRP
#' documentation, algorithmic MRP eligibility, and reporting thresholds.
#' Depending on `report_period_boundary`, encounters are filtered according
#' to either their hospital stay or their ward stay.
#'
#' @param frontend_table A data frame containing merged front-end data,
#'   including patient, encounter, ward, medication analysis, MRP
#'   documentation, and processing exclusion information.
#' @param report_period_start A character string specifying the start of the
#'   reporting period in `"YYYY-MM-DD"` format.
#' @param report_period_end A character string specifying the end of the
#'   reporting period in `"YYYY-MM-DD"` format.
#' @param report_period_boundary A character string specifying the temporal
#'   boundary used for filtering. Must be either `"hospital_stay"` or
#'   `"ward_stay"`.
#' @param calendar_week_reference_date_col A date or date-time column used
#'   as the reference for calculating the calendar week. The column should
#'   be supplied unquoted.
#' @param first_ward_stay_and_meda_filter A logical flag indicating whether to
#'  restrict the data to the first ward stay and its first medication analysis
#'
#' @return A data frame containing enriched front-end summary data restricted
#'   to the specified reporting period. The result includes derived variables
#'   for calendar week, encounter verification, processing exclusions,
#'   medication analyses, MRP documentation, algorithmic MRP eligibility,
#'   patient-count thresholds, and renamed encounter and ward identifiers.
#'
#' @details
#' The resulting data includes the following derived variables:
#' \itemize{
#'   \item `calendar_week`: ISO calendar week derived from the specified
#'     reference date.
#'   \item `Kontraindikation`: Renamed from `mrp_pigrund___21`.
#'   \item `main_enc_id`: Renamed from `fall_fhir_main_enc_id`.
#'   \item `ward_name`: Renamed from `fall_station`.
#'   \item `unverified_pat_or_sub_enc`: Indicates whether the patient or
#'     encounter is unverified.
#'   \item `main_enc_any_processing_exclusion_fe`: Indicates whether any
#'     main-encounter processing exclusion exists, excluding
#'     `not_in_inclusion_criteria`.
#'   \item `main_enc_not_in_inclusion_criteria`: Indicates whether the main
#'     encounter has a `not_in_inclusion_criteria` exclusion.
#'   \item `sub_enc_any_processing_exclusion_fe`: Indicates whether any
#'     sub-encounter processing exclusion exists, excluding
#'     `not_in_inclusion_criteria`.
#'   \item `sub_enc_all_processing_exclusion_fe`: Indicates whether all
#'     observations in a sub-encounter have a processing exclusion, excluding
#'     `not_in_inclusion_criteria`.
#'   \item `sub_enc_any_completed_medication_analysis`: Indicates whether a
#'     completed medication analysis exists for the sub-encounter.
#'   \item `sub_enc_any_MRP`: Indicates whether completed MRP documentation
#'     exists for the sub-encounter.
#'   \item `sub_enc_any_algorithmic_MRP`: Indicates whether algorithmic MRP
#'     documentation exists for the sub-encounter.
#'   \item `eligible_for_algorithmic_MRP_calculation`: Indicates whether the
#'     encounter meets the implemented criteria for algorithmic MRP
#'     calculation, including more than 14 days since discharge, a completed
#'     medication analysis, and study Phase B.
#'   \item `overall_count_less_than_5`: Indicates whether fewer than five
#'     distinct patients are present in the complete result.
#'   \item `ward_count_less_than_5`: Indicates whether fewer than five
#'     distinct patients are present within the ward.
#'   \item `ward_week_count_less_than_5`: Indicates whether fewer than five
#'     distinct patients are present within the ward and calendar week.
#'   \item `FAS2_1_inclusion`: Indicates whether the encounter is included in
#'   the first full analysis set (FAS2.1) based on ward stay duration and completed medication analysis.
#'   \item `valid_for_counting`: Indicates whether the encounter is valid for counting based on processing
#'   exclusions and verification status.
#' }
#'
#' For `report_period_boundary = "hospital_stay"`, observations are retained
#' when `fall_ent_dat` is missing or is greater than or equal to the later of
#' `ward_start` and `report_period_start`, and `fall_aufn_dat` is earlier than
#' the earlier of `ward_end` and `report_period_end`.
#'
#' For `report_period_boundary = "ward_stay"`, observations are retained
#' when `enc_period_start` is greater than or equal to the later of
#' `ward_start` and `report_period_start`, and earlier than the earlier of
#' `ward_end` and `report_period_end`.
#'
#' @importFrom dplyr distinct
#' @importFrom dplyr filter
#' @importFrom dplyr group_by
#' @importFrom dplyr if_else
#' @importFrom dplyr mutate
#' @importFrom dplyr n_distinct
#' @importFrom dplyr rename
#' @importFrom dplyr ungroup
#' @importFrom stringr str_detect
#'
#' @export
prepareFeSummaryData <- function(frontend_table, report_period_start, report_period_end,
                                 report_period_boundary = c("hospital_stay", "ward_stay"),
                                 calendar_week_reference_date_col,
                                 first_ward_stay_and_meda_filter = FALSE) {
  frontend_summary_prep <- frontend_table |>
    CombineWardsForAnalysis() |>
    dplyr::mutate(
      processing_exclusion_reason = dplyr::if_else(is.na(fall_station),
        stringr::str_remove_all(
          processing_exclusion_reason,
          "(?:^|;)(?:ambiguous_(?:meda|mrp|ret)_ward_link|unresolved_meda_ward_link|no_matching_ward_stay_period_information|no_matching_Versorgungsstellenkontakt_enc_id_for_ward|missing_Versorgungsstellenkontakt_start_or_end_date)\\|sub_encounter\\|linkage_issues(?=;|$)"
        ),
        processing_exclusion_reason
      )
    ) |>
    addFirstEncPeriodStartPerMainEnc(
      grouping_vars = c("pat_id", "fall_fhir_main_enc_id"),
      time_var = enc_period_start
    ) |>
    addCalendarWeek(reference_date_col = {{ calendar_week_reference_date_col }}) |>
    calculateWardStayPeriod() |>
    dplyr::mutate(unverified_pat_or_sub_enc = dplyr::if_else(
      patient_complete == "Unverified" | fall_complete == "Unverified",
      TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::group_by(fall_fhir_main_enc_id) |>
    dplyr::mutate(main_enc_any_processing_exclusion_fe = dplyr::if_else(any(
      !is.na(processing_exclusion_reason) &
        stringr::str_detect(
          processing_exclusion_reason,
          pattern = "main_encounter"
        ) &
        stringr::str_detect(
          processing_exclusion_reason,
          pattern = "not_in_inclusion_criteria",
          negate = TRUE
        )
    ), TRUE, FALSE, missing = FALSE)) |>
    dplyr::mutate(main_enc_not_in_inclusion_criteria = dplyr::if_else(
      any(stringr::str_detect(
        processing_exclusion_reason,
        pattern = "not_in_inclusion_criteria"
      )), TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::mutate(sub_enc_all_processing_exclusion_fe = dplyr::if_else(
      all(
        !is.na(processing_exclusion_reason) &
          stringr::str_detect(
            processing_exclusion_reason,
            pattern = "sub_encounter"
          ) &
          stringr::str_detect(
            processing_exclusion_reason,
            pattern = "not_in_inclusion_criteria",
            negate = TRUE
          )
      ), TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::ungroup() |>
    dplyr::group_by(fall_fhir_main_enc_id, fall_station) |>
    dplyr::mutate(sub_enc_any_completed_medication_analysis = dplyr::if_else(
      any(!is.na(meda_id) &
        medikationsanalyse_complete == "Complete"), TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::mutate(sub_enc_any_MRP = dplyr::if_else(
      any(!is.na(mrp_id) &
        mrpdokumentation_validierung_complete == "Complete"), TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::mutate(sub_enc_any_algorithmic_MRP = dplyr::if_else(
      any(!is.na(ret_id) &
        retrolektive_mrpbewertung_complete != "Unverified"), TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::mutate(sub_enc_any_processing_exclusion_fe = dplyr::if_else(
      any(
        !is.na(processing_exclusion_reason) &
          stringr::str_detect(
            processing_exclusion_reason,
            pattern = "sub_encounter"
          ) &
          stringr::str_detect(
            processing_exclusion_reason,
            pattern = "not_in_inclusion_criteria",
            negate = TRUE
          )
      ), TRUE, FALSE, missing = FALSE
    )) |>
    dplyr::ungroup() |>
    dplyr::mutate(eligible_for_algorithmic_MRP_calculation = dplyr::if_else(
      ((as.Date(report_period_end) - as.Date(fall_ent_dat)) > 14) &
        sub_enc_any_completed_medication_analysis &
        actual_fall_studienphase == "PhaseB",
      TRUE, FALSE, missing = FALSE
    ), .after = sub_enc_any_MRP) |>
    dplyr::rename(
      Kontraindikation = mrp_pigrund___21,
      main_enc_id = fall_fhir_main_enc_id,
      ward_name = fall_station
    ) |>
    mergeWardStartsAndEnds() |>
    resolveReportingPeriod(report_period_start, report_period_end, report_period_boundary)

  if (first_ward_stay_and_meda_filter) {
    uncertain_first <- frontend_summary_prep |>
      dplyr::filter(is.na(ward_name), possible_first_contact, unresolved_in_period | uncertain_period, is.na(enc_id) | uncertain_period) |>
      dplyr::mutate(
        uncertain_period = TRUE, counted_meda_id = meda_id,
        dplyr::across(c(mrp_id, ret_id, retrolektive_mrpbewertung_complete), ~
          dplyr::if_else(!is.na(meda_id) & medikationsanalyse_complete %in% "Complete", .x, NA))
      )
    # Tied first contacts can establish case membership even when the analysis is indeterminate.
    first_cases <- uncertain_first |>
      dplyr::filter(unresolved_in_period, all_contacts_first) |>
      dplyr::mutate(
        uncertain_period = FALSE,
        dplyr::across(c(
          meda_id, counted_meda_id, mrp_id, ret_id, medikationsanalyse_complete,
          retrolektive_mrpbewertung_complete
        ), ~ .x[NA_integer_]),
        sub_enc_any_completed_medication_analysis = FALSE,
        sub_enc_any_MRP = FALSE, sub_enc_any_algorithmic_MRP = FALSE,
        eligible_for_algorithmic_MRP_calculation = FALSE
      )
    frontend_summary_prep <- filterFullAnalysisSet1(
      dplyr::filter(frontend_summary_prep, !is.na(ward_name) | (unresolved_in_period & !is.na(enc_id))),
      main_enc_id = main_enc_id,
      sub_enc_id = enc_id,
      enc_period_start = enc_period_start,
      meda_id = meda_id,
      first_enc_period_start_col = first_enc_period_start_per_main_enc
    ) |>
      dplyr::bind_rows(first_cases, uncertain_first) |>
      # include patient in analysis set fas2.1 if the ward stay >= 7 days & or if its is less
      # but medication analysis was recorded
      dplyr::mutate(
        FAS2_1_inclusion = dplyr::if_else(
          !is.na(ward_stay_period) &
            (
              ward_stay_period >= 7 |
                (ward_stay_period < 7 & sub_enc_any_completed_medication_analysis)
            ),
          TRUE,
          FALSE,
          missing = FALSE
        )
      )
  }

  if (report_period_boundary == "hospital_stay") {
    # Filter for encounters that fall within the reporting period based on fall_ent_dat and fall_aufn_dat
    # (as approximation the hospital stay is used and therefore the fall_ent_dat is used to determine if the encounter
    # is on the ward within the reporting period)
    frontend_summary_prep <- frontend_summary_prep |>
      dplyr::filter(uncertain_period | unresolved_in_period | is.na(fall_ent_dat) | fall_ent_dat >= pmax(as.POSIXct(ward_start), as.POSIXct(report_period_start))) |>
      dplyr::filter(uncertain_period | unresolved_in_period | fall_aufn_dat < pmin(as.POSIXct(ward_end), as.POSIXct(report_period_end))) |>
      dplyr::distinct()
  } else if (report_period_boundary == "ward_stay") {
    # Filter for encounters that start within the reporting period based on enc_period_start and curated_enc_period_end
    frontend_summary_prep <- frontend_summary_prep |>
      dplyr::filter(uncertain_period | unresolved_in_period | enc_period_start >= pmax(as.POSIXct(ward_start), as.POSIXct(report_period_start))) |>
      dplyr::filter(uncertain_period | unresolved_in_period | enc_period_start < pmin(as.POSIXct(ward_end), as.POSIXct(report_period_end))) |>
      dplyr::distinct()
  }

  frontend_summary_prep <- frontend_summary_prep |>
    dplyr::mutate(calendar_week = dplyr::if_else(is.na(ward_name) & is.na({{ calendar_week_reference_date_col }}), "Unknown", calendar_week)) |>
    dplyr::mutate(valid_for_counting = !main_enc_any_processing_exclusion_fe &
      !sub_enc_any_processing_exclusion_fe &
      !main_enc_not_in_inclusion_criteria &
      !unverified_pat_or_sub_enc) |>
    dplyr::ungroup()

  return(frontend_summary_prep |> setReportingThresholds())
}

setReportingThresholds <- function(data) {
  data |>
    dplyr::mutate(overall_count_less_than_5 = dplyr::n_distinct(
      pat_id[valid_for_counting],
      na.rm = TRUE
    ) < 5) |>
    dplyr::group_by(ward_name) |>
    dplyr::mutate(ward_count_less_than_5 = dplyr::n_distinct(
      pat_id[valid_for_counting],
      na.rm = TRUE
    ) < 5) |>
    dplyr::ungroup() |>
    dplyr::group_by(ward_name, calendar_week) |>
    dplyr::mutate(ward_week_count_less_than_5 = dplyr::n_distinct(
      pat_id[valid_for_counting],
      na.rm = TRUE
    ) < 5) |>
    dplyr::ungroup()
}

# ----------------------------------------------------------------------------------#

#' Merge Front-End Data into F1 Dataset
#'
#' Enhances the F1 dataset by merging selected front-end documentation metrics
#' (e.g., medication analysis, MRP documentation) into each encounter based on
#' patient and encounter identifiers.
#'
#' @param F1_data A data frame containing F1 base population metrics, typically generated by
#' `prepareF1data()`.
#' @param frontend_summary_data A data frame of front-end documentation data, typically generated
#' by `prepareFeSummaryData()`.
#'
#' @return A data frame where `F1_data` is enriched with selected variables from `frontend_summary_data`,
#' joined on patient and encounter keys. If multiple rows match, the one with the earliest
#' `meda_dat` (medication analysis date) per group is selected using `selectMin()`.
#'
#' @details
#' The join is performed on the following variables:
#' \itemize{
#'   \item `pat_id`
#'   \item `main_enc_id`
#'   \item `enc_id`
#'   \item `record_id`
#'   \item `fall_id_cis`
#'   \item `ward_name`
#'   \item `main_enc_any_processing_exclusion_fe`
#' }
#'
#' The function retains only one row per group of interest using `selectMin()` based on the minimum
#' `meda_dat`.
#'
#' The merged variables include:
#' \itemize{
#'   \item `meda_id`, `meda_dat`, `medikationsanalyse_complete`
#'   \item `mrp_id`, `Kontraindikation`, `mrp_ip_klasse_01`, `mrp_ip_klasse`
#'   \item `mrp_dokup_hand_emp_akz`, `mrpdokumentation_validierung_complete`
#' }
#'
#' @seealso [prepareF1data()], [prepareFeSummaryData()], [selectMin()]
#'
#' @importFrom dplyr left_join distinct
#' @export
addFeDataToF1data <- function(F1_data, frontend_summary_data) {
  F1_data_with_fe <- F1_data |>
    dplyr::left_join(
      frontend_summary_data |>
        dplyr::distinct(main_enc_id, main_enc_any_processing_exclusion_fe),
      by = c("main_enc_id")
    ) |>
    dplyr::left_join(
      frontend_summary_data |>
        dplyr::distinct(
          pat_id, main_enc_id, enc_id, record_id, fall_id_cis,
          ward_name, meda_id, meda_dat, medikationsanalyse_complete,
          mrp_id, Kontraindikation, mrp_ip_klasse_01, mrp_ip_klasse,
          mrp_dokup_hand_emp_akz, mrpdokumentation_validierung_complete
        ),
      by = c(
        "pat_id", "main_enc_id", "enc_id", "record_id",
        "fall_id_cis", "ward_name"
      )
    ) |>
    selectMin(
      grouping_variables = c(
        "pat_id", "main_enc_id", "enc_id",
        "record_id", "fall_id_cis", "calendar_week",
        "ward_name"
      ),
      selection_variable = meda_dat
    )

  return(F1_data_with_fe)
}
