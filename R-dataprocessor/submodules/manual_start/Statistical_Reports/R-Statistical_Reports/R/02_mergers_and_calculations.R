#' Get First Case Date from Fall Front-End Data
#'
#' Determines the earliest documented case admission date in the fall front-end
#' dataset.
#'
#' @param frontend_summary_data A data frame containing fall front-end documentation data.
#'   The table must include a `fall_aufn_dat` column representing the case
#'   admission date.
#'
#' @return A `Date` value representing the earliest non-missing `fall_aufn_dat`
#'   in the provided table.
#'
#' @details
#' The function filters the input table to remove rows with missing
#' `fall_aufn_dat` values and then calculates the minimum admission date using
#' `min(..., na.rm = TRUE)`. The resulting value is returned as a single scalar.
#'
#' @importFrom dplyr filter summarise pull
#'
#' @export
getFirstCaseDateInFe <- function(frontend_summary_data) {
  first_case_date_in_fe <- frontend_summary_data |>
    dplyr::filter(!is.na(fall_aufn_dat)) |>
    dplyr::summarise(first_case_date = min(fall_aufn_dat, na.rm = TRUE)) |>
    dplyr::pull(first_case_date) |>
    as.Date()
  return(first_case_date_in_fe)
}

#' Get Last Case Date from Fall Front-End Data
#'
#' Determines the most recent documented case admission date in the fall
#' front-end dataset.
#'
#' @param frontend_summary_data A data frame containing fall front-end documentation
#'   data. The table must include a `fall_aufn_dat` column representing the
#'   case admission date.
#'
#' @return A `Date` value representing the latest non-missing `fall_aufn_dat`
#'   in the provided table.
#'
#' @details
#' The function filters the input table to remove rows with missing
#' `fall_aufn_dat` values and then calculates the maximum admission date using
#' `max(..., na.rm = TRUE)`. The resulting value is extracted and converted to
#' `Date` before being returned as a single scalar.
#'
#' @importFrom dplyr filter summarise pull
#'
#' @export
getLastCaseDateInFe <- function(frontend_summary_data) {
  last_case_date_in_fe <- frontend_summary_data |>
    dplyr::filter(!is.na(fall_aufn_dat)) |>
    dplyr::summarise(last_case_date = max(fall_aufn_dat, na.rm = TRUE)) |>
    dplyr::pull(last_case_date) |>
    as.Date()
  return(last_case_date_in_fe)
}

#' Get First Ward Start Date
#'
#' Retrieves the earliest INTERPOLAR ward start date from the configured
#' phase variables.
#'
#' The function extracts configured ward start dates from the ETL variable
#' list and returns the earliest valid date. If no valid ward start date is
#' available, a warning is issued and `NA` is returned.
#'
#' @return A Date object containing the earliest configured ward start date,
#'   or `NA` if no valid date is available.
#'
#' @export
getFirstWardStart <- function() {
  interpolar_ward_starts <- etlutils::extractVariablesListValues("PHASES_WARD", "phase_a_start")
  minimum_start_date <- min(as.Date(interpolar_ward_starts), na.rm = TRUE)
  if (is.infinite(minimum_start_date)) {
    warning("No valid minimum ward start date found. Returning NA. Please check the PHASES_WARD definitions.")
    return(as.Date(NA))
  }
  return(minimum_start_date)
}

#' Get Ward Start and End Dates
#'
#' Retrieves configured INTERPOLAR ward names and their corresponding start
#' and end dates from the phase definitions.
#'
#' The function extracts ward names, phase A start dates, and phase B end
#' dates from the `PHASES_WARD` configuration and combines them into a data
#' frame. Warnings are issued if missing start or end dates are detected.
#'
#' @return A data frame containing the ward names and their corresponding
#'   start and end dates with the columns `ward_name`, `ward_start`, and
#'   `ward_end`.
#'
#' @export
getWardStartsAndEnds <- function() {
  interpolar_ward_names <- etlutils::extractVariablesListValues("PHASES_WARD", "ward_name")
  interpolar_ward_starts <- etlutils::extractVariablesListValues("PHASES_WARD", "phase_a_start")
  interpolar_ward_ends <- etlutils::extractVariablesListValues("PHASES_WARD", "phase_b_end")

  if (any(is.na(interpolar_ward_starts))) {
    warning("Some phase_a_start dates are NA. Please check the PHASES_WARD definitions.")
  }

  if (any(is.na(interpolar_ward_ends))) {
    warning("Some phase_b_end are NA. Please check the PHASES_WARD definitions.")
  }

  interpolar_wards_start_end_data <- data.frame(
    ward_name = interpolar_ward_names,
    ward_start = as.Date(interpolar_ward_starts),
    ward_end = as.Date(interpolar_ward_ends)
  )

  return(interpolar_wards_start_end_data)
}

#' Merge Ward Start and End Dates
#'
#' Adds configured INTERPOLAR ward start and end dates to a data frame based
#' on matching ward names.
#'
#' The function retrieves ward start and end dates from the configured
#' `PHASES_WARD` definitions and joins them to the input data using the
#' specified ward name column. A warning is issued if records cannot be
#' matched to a defined ward period.
#'
#' @param data A data frame containing ward information.
#' @param ward_name_col A character string specifying the column containing
#'   ward names used for matching with the configured ward definitions.
#'   Defaults to `"ward_name"`.
#'
#' @return A data frame containing the original data with additional
#'   `ward_start` and `ward_end` columns containing the corresponding ward
#'   start and end dates.
#'
#' @importFrom dplyr left_join
#'
#' @export
mergeWardStartsAndEnds <- function(data, ward_name_col = "ward_name") {
  interpolar_wards_start_end_data <- getWardStartsAndEnds()

  data <- data |>
    dplyr::left_join(
      interpolar_wards_start_end_data,
      by = setNames("ward_name", ward_name_col)
    )

  if (any(!is.na(data[[ward_name_col]]) & (is.na(data$ward_start) | is.na(data$ward_end)))) {
    warning(paste0(
      "Some records could not be matched to a defined ward start/end period. ",
      "Run the statistical report with local output and inspect the generated frontend_table_XXX.html ",
      "files in outputLocal to check whether all records have a matched fall_station value."
    ))
  }

  return(data)
}

#' Get Last Ward End Date
#'
#' Retrieves the latest INTERPOLAR ward end date from the configured phase
#' variables.
#'
#' The function extracts configured ward end dates from the ETL variable list
#' and returns the latest valid date. If no valid ward end date is available,
#' a warning is issued and `NA` is returned.
#'
#' @return A Date object containing the latest configured ward end date, or
#'   `NA` if no valid date is available.
#'
#' @export
getLastWardEnd <- function() {
  interpolar_ward_ends <- etlutils::extractVariablesListValues("PHASES_WARD", "phase_b_end")
  maximum_end_date <- max(as.Date(interpolar_ward_ends), na.rm = TRUE)

  if (is.infinite(maximum_end_date)) {
    warning("No valid maximum ward end date found. Returning NA. Please check the PHASES_WARD definitions.")
    return(as.Date(NA))
  }

  return(maximum_end_date)
}

#' Add Calendar Week to a Data Frame
#'
#' Adds an ISO calendar week column to a data frame based on a
#' reference date column. The resulting calendar_week column is
#' formatted as "YYYY-WW", where YYYY is the ISO year and WW
#' is the zero-padded ISO week number.
#'
#' The new column is inserted immediately after the reference date
#' column. The reference date column is supplied using tidy evaluation,
#' so it should be passed as an unquoted column name.
#'
#' @param data A data frame containing the reference date column.
#' @param reference_date_col A date or date-time column used to
#' determine the ISO calendar year and week. The column should be
#' supplied without quotation marks.
#'
#' @return A data frame containing all columns from data and an
#' additional calendar_week column formatted as "YYYY-WW".
#'
#' @importFrom dplyr mutate
#' @importFrom data.table isoyear isoweek
#'
#' @seealso [data.table::isoyear()], [data.table::isoweek()], [dplyr::mutate()]
#' @export
addCalendarWeek <- function(data, reference_date_col) {
  data_with_calendar_week <- data |>
    dplyr::mutate(
      calendar_week = paste0(
        data.table::isoyear({{ reference_date_col }}), "-",
        sprintf("%02d", data.table::isoweek({{ reference_date_col }}))
      ),
      .after = {{ reference_date_col }}
    )
  return(data_with_calendar_week)
}

#' Add First Encounter Period Start per Main Encounter
#'
#' Adds the first encounter period start to each observation belonging
#' to the same combination of grouping variables.
#'
#' The function excludes observations with missing grouping variables
#' when calculating the first encounter period start. For each remaining
#' group, the earliest non-missing value of `time_var` is determined. If
#' all values of `time_var` within a group are missing, the resulting
#' value is `NA`. The calculated values are then joined back to the
#' original data, preserving observations with missing grouping variables.
#'
#' @param data A data frame containing encounter period information.
#' @param grouping_vars A character vector specifying the variables used
#'   to define groups. Defaults to `c("pat_id", "main_enc_id")`.
#' @param time_var A date or date-time column used to determine the first
#'   encounter period start. The column should be supplied unquoted.
#'
#' @return A data frame containing the original columns and an additional
#'   `first_enc_period_start_per_main_enc` column, positioned immediately
#'   after `time_var`.
#'
#' @importFrom dplyr all_of
#' @importFrom dplyr across
#' @importFrom dplyr filter
#' @importFrom dplyr if_any
#' @importFrom dplyr left_join
#' @importFrom dplyr relocate
#' @importFrom dplyr summarise
#' @importFrom dplyr group_by
#'
#' @export
addFirstEncPeriodStartPerMainEnc <- function(
  data,
  grouping_vars = c("pat_id", "main_enc_id"),
  time_var = enc_period_start
) {
  first_dates <- data |>
    dplyr::filter(!dplyr::if_any(dplyr::all_of(grouping_vars), is.na)) |>
    dplyr::group_by(dplyr::across(dplyr::all_of(grouping_vars))) |>
    dplyr::summarise(
      first_enc_period_start_per_main_enc =
        if (all(is.na({{ time_var }}))) {
          {{ time_var }}[NA_integer_]
        } else {
          min({{ time_var }}, na.rm = TRUE)
        },
      .groups = "drop"
    )

  data |>
    dplyr::left_join(first_dates, by = grouping_vars) |>
    dplyr::relocate(first_enc_period_start_per_main_enc, .after = {{ time_var }})
}

#' Calculate Ward Stay Period
#'
#' Calculates the duration of a ward stay based on the difference between
#' encounter period end and start timestamps.
#'
#' The resulting ward stay duration is calculated in days and added as a new
#' column named `ward_stay_period`.
#'
#' @param frontend_table A data frame containing encounter period start and
#'   end information.
#'
#' @return A data frame containing the original data and an additional
#'   `ward_stay_period` column representing the ward stay duration in days.
#'
#' @importFrom dplyr mutate
#'
#' @export
calculateWardStayPeriod <- function(frontend_table) {
  frontend_table_with_ward_stay <- frontend_table |>
    dplyr::mutate(ward_stay_period = curated_enc_period_end - enc_period_start) |>
    dplyr::mutate(ward_stay_period = as.numeric(ward_stay_period, units = "days")) |>
    dplyr::relocate(ward_stay_period, .after = curated_enc_period_end)
}

#' Merge Patient and Encounter Data
#'
#' This function merges patient-level data with encounter-level data into a unified dataset.
#' It extracts the patient ID from the `enc_patient_ref` column in the encounter data and
#' then joins the patient details using that ID.
#'
#' @param patient_table A data frame containing patient information, including at least:
#'   - `pat_id`: FHIR patient ID
#'   - Additional patient attributes such as birthdate
#' @param encounter_table A data frame containing encounter information, including at least:
#'   - `enc_patient_ref`: A reference to the patient (format: "Patient/<pat_id>")
#'   - Other encounter attributes such as `enc_id`, `enc_type_code_Kontaktebene`, etc.
#'
#' @return A data frame that merges the encounter data with patient data, based on the extracted
#' patient ID. The resulting table includes all columns from both input tables.
#'
#' @details
#' The function performs the following steps:
#' 1. Extracts the `pat_id` from the `enc_patient_ref` string in the `encounter_table`.
#' 2. Performs a left join between the encounter table and the patient table using `pat_id` as the key.
#'
#' This merged dataset is used for further filtering, enrichment, or analysis involving both patient
#' and encounter context.
#'
#' @importFrom dplyr mutate left_join select relocate
#' @export

mergePatEnc <- function(patient_table, encounter_table) {
  merged_table <- encounter_table |>
    dplyr::mutate(pat_id = sub("^Patient/", "", enc_patient_ref), .keep = "unused") |>
    dplyr::left_join(
      patient_table |>
        dplyr::select(c(pat_id, pat_birthdate)) |>
        dplyr::distinct(),
      by = "pat_id"
    ) |>
    dplyr::relocate(
      enc_identifier_value,
      pat_id,
      enc_partof_calculated_ref,
      enc_class_code,
      enc_type_code_Kontaktebene,
      enc_type_code_Kontaktart,
      pat_birthdate,
      enc_period_start,
      enc_period_end,
      enc_status,
      .after = enc_id
    )
  return(merged_table)
}

#------------------------------------------------------------------------------#
#' Add Curated Encounter End Date
#'
#' This function adds a new column `curated_enc_period_end` to the encounter table,
#' handling missing (`NA`) end dates for ongoing hospital stays. If the encounter
#' is marked as `"in-progress"` and has no `enc_period_end`, the current system
#' date is inserted to allow downstream time-based operations.
#'
#' @param encounter_table A data frame containing encounter-level data, with columns
#'   `enc_period_end` and `enc_status`.
#'
#' @return A data frame identical to `encounter_table` with an added column
#'   `curated_enc_period_end`, located immediately after `enc_period_end`.
#'
#' @details
#' The function is especially useful for ensuring valid time intervals in joins
#' or filters where open-ended encounters (i.e., missing `enc_period_end`)
#' would otherwise break logic or be excluded.
#'
#' - If `enc_period_end` is `NA` and `enc_status` is `"in-progress"`, then
#'   `curated_enc_period_end` is set to the current system date (`Sys.Date()`).
#' - If `enc_period_end` is `NA` and `enc_status` is `"onleave"`, then
#'  `curated_enc_period_end` is set to `enc_period_start`.
#' - Otherwise, `curated_enc_period_end` takes the value of `enc_period_end`.
#'
#' If any `curated_enc_period_end` values remain `NA` after this process,
#' a warning is issued and those rows are printed for review. The function also
#' updates the `processing_exclusion_reason` column to indicate the presence of
#' `NA` values in `curated_enc_period_end`: "NA_in_curated_enc_period_end".
#'
#' @importFrom dplyr mutate case_when relocate
#' @export
addCuratedEncPeriodEnd <- function(encounter_table) {
  encounter_table_with_curated_enc_period_end <- encounter_table |>
    dplyr::mutate(curated_enc_period_end = dplyr::case_when(
      is.na(enc_period_end) & enc_status == "in-progress" ~ Sys.time(),
      is.na(enc_period_end) & enc_status == "onleave" ~ enc_period_start,
      TRUE ~ enc_period_end
    )) |>
    dplyr::relocate(curated_enc_period_end, .after = enc_period_end)

  if (any(is.na(encounter_table_with_curated_enc_period_end$curated_enc_period_end))) {
    encounter_table_with_curated_enc_period_end <- encounter_table_with_curated_enc_period_end |>
      dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
        is.na(curated_enc_period_end),
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "NA_in_curated_enc_period_end",
          level = "sub_encounter",
          type = "data_issues"
        ),
        processing_exclusion_reason
      ))
    print(
      encounter_table_with_curated_enc_period_end |>
        dplyr::filter(is.na(curated_enc_period_end)),
      width = 1000
    )
    warning("There are NA values in curated_enc_period_end. Please check the data.")
  }
  return(encounter_table_with_curated_enc_period_end)
}

#------------------------------------------------------------------------------#

#' Add Main Encounter ID from the Calculated FHIR Reference
#'
#' Identifies the top-level encounter for each row, used to determine the main
#' encounter's admission date and to map encounters to frontend data.
#' Uses the main encounter reference prepared by cds2db for each row. A valid
#' relative reference of the form `Encounter/<id>` supplies `main_enc_id`.
#' Missing, blank or invalid references yield `NA`, trigger a warning and add
#' `encounter_without_main_enc_id` to the processing exclusion reasons.
#'
#' @param encounter_table Encounter data with `enc_id`,
#'   `enc_main_encounter_calculated_ref` and `processing_exclusion_reason` columns.
#'
#' @return Distinct rows with `main_enc_id` added and exclusion reasons updated.
#' @export
addMainEncId <- function(encounter_table) {
  encounter_table_with_main_enc <- encounter_table |>
    dplyr::mutate(main_enc_id = dplyr::if_else(
      grepl("^Encounter/[^/[:space:]]+$", enc_main_encounter_calculated_ref),
      sub("^Encounter/", "", enc_main_encounter_calculated_ref),
      NA_character_
    )) |>
    dplyr::relocate(main_enc_id, .after = enc_id) |>
    dplyr::distinct()

  if (any(is.na(encounter_table_with_main_enc$main_enc_id))) {
    encounter_table_with_main_enc <- encounter_table_with_main_enc |>
      dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
        is.na(main_enc_id),
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "encounter_without_main_enc_id",
          level = "sub_encounter",
          type = "data_issues"
        ),
        processing_exclusion_reason
      ))
    print(encounter_table_with_main_enc |>
      dplyr::filter(is.na(main_enc_id)), width = 1000)
    warning("Some encounters have no calculated main_enc_id.
            Please check the data.")
  }

  return(encounter_table_with_main_enc)
}


#------------------------------------------------------------------------------#

#' Add Main Encounter Period Start to Encounter Table
#'
#' This function adds a new column `main_enc_period_start` to the encounter table.
#' It retrieves the `enc_period_start` date from the main (Einrichtungskontakt) encounter associated
#' with each record and joins it based on the `main_enc_id`.
#'
#' @param encounter_table_with_main_enc A data frame or tibble that contains encounter records
#'   with an existing `main_enc_id` column (usually created by \code{\link{addMainEncId}}).
#'   The table must include at least:
#'   - `enc_id`: Encounter ID
#'   - `main_enc_id`: ID of the main (Einrichtungskontakt) encounter
#'   - `enc_period_start`: Start date of the encounter period
#'
#' @return A data frame or tibble with an additional column:
#'   - `main_enc_period_start`: The `enc_period_start` date corresponding to the `main_enc_id`.
#'     This represents the start date of the primary encounter for each record.
#'   - `main_enc_age_at_admission`: The main encounter's age if the snapshot stores ages.
#'
#' @details
#' The function performs a left join between the encounter table and a mapping
#' of `main_enc_id` to `enc_period_start`. It ensures that each encounter record
#' has easy access to the start date of its top-level (Einrichtungskontakt) encounter period.
#' The new column is relocated immediately after `main_enc_id` for better readability.
#' If any encounters cannot be assigned a `main_enc_period_start`, a warning is issued,
#' and those records are printed for review. The `processing_exclusion_reason` column
#' is updated to indicate these cases: "encounter_without_main_enc_period_start".
#'
#' @importFrom dplyr left_join select rename relocate
#' @export
addMainEncPeriodStart <- function(encounter_table_with_main_enc) {
  encounter_table_with_MainEncPeriodStart <- encounter_table_with_main_enc |>
    dplyr::left_join(
      encounter_table_with_main_enc |>
        dplyr::select(
          main_enc_id = enc_id, main_enc_period_start = enc_period_start,
          # A birthday between admission and transfer can change the ward encounter's age.
          dplyr::any_of(c(main_enc_age_at_admission = "enc_age_at_admission"))
        ),
      by = "main_enc_id"
    ) |>
    dplyr::relocate(main_enc_period_start, .after = main_enc_id) |>
    dplyr::arrange(
      main_enc_period_start, enc_class_code, enc_type_code_Kontaktebene,
      enc_period_start, enc_period_end
    )

  if (any(is.na(encounter_table_with_MainEncPeriodStart$main_enc_period_start))) {
    encounter_table_with_MainEncPeriodStart <- encounter_table_with_MainEncPeriodStart |>
      dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
        is.na(main_enc_period_start),
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "encounter_without_main_enc_period_start",
          level = "sub_encounter",
          type = "data_issues"
        ),
        processing_exclusion_reason
      ))
    print(encounter_table_with_MainEncPeriodStart |>
      dplyr::filter(is.na(main_enc_period_start)), width = 1000)
    warning("Some encounters have no determined main_enc_period_start.
            Please check the data.")
  }

  return(encounter_table_with_MainEncPeriodStart)
}

#------------------------------------------------------------------------------#
#' Restrict Data to Defined Wards
#'
#' Filters a front-end dataset to retain only records belonging to configured
#' INTERPOLAR wards.
#'
#' The function retrieves the defined ward names from the `PHASES_WARD`
#' configuration and keeps only records whose `fall_station` value matches
#' one of these wards. Duplicate rows are removed. A warning is issued if
#' any records have a missing `fall_station` value.
#'
#' @param merged_pat_fall_fe_table A data frame containing front-end patient
#'   and encounter information, including the `fall_station` column.
#'
#' @return A data frame containing only records assigned to defined
#'   INTERPOLAR wards, with duplicate rows removed.
#'
#' @importFrom dplyr distinct
#' @importFrom dplyr filter
#'
#' @export
restrictToDefinedWards <- function(merged_pat_fall_fe_table) {
  interpolar_wards <- etlutils::extractVariablesListValues("PHASES_WARD", "ward_name")

  if (any(is.na(merged_pat_fall_fe_table$fall_station))) {
    warning(paste0(
      "Some fall_station values are NA. Please check the data. ",
      "Run the statistical report with local output and inspect the generated frontend_table_XXX.html ",
      "files in outputLocal to check whether all records have a matched fall_station value."
    ))
  }

  merged_pat_fall_fe_table_restricted_to_defined_wards <- merged_pat_fall_fe_table |>
    dplyr::mutate(fall_station = dplyr::na_if(fall_station, "")) |>
    dplyr::filter(fall_station %in% interpolar_wards | (is.na(fall_station) & !is.na(fall_fhir_main_enc_id))) |>
    dplyr::distinct()

  return(merged_pat_fall_fe_table_restricted_to_defined_wards)
}

#------------------------------------------------------------------------------#

#' Calculate Patient Age at Main Encounter Start
#'
#' This function calculates the patient's age at the start of the main encounter period
#' (Einrichtungskontakt) by computing the difference between the main encounter start date and the
#' patient's birthdate. It adds a new column `age_at_hospitalization` to the merged table.
#' The age is calculated in completed calendar years.
#' If the age already exists in the dataset (e.g., from a pre-calculated column), it can be used
#' directly by specifying the `age_at_admission` parameter in the format: `age_at_admission = "column_name"`.
#'
#' @param merged_table_with_MainEncPeriodStart A data frame or tibble containing merged patient
#'   and encounter data. It must include the columns `pat_birthdate` (patient's birth date)
#'   and `main_enc_period_start` (start date of the main encounter (Einrichtungskontakt)).
#' @param main_enc_period_start The column name representing the start date of the main encounter period.
#' @param pat_birthdate The column name representing the patient's birth date.
#' @param age_at_admission Optional. The column name representing the patient's age at admission, if already available.
#'
#' @return A data frame or tibble with an additional column:
#'   - `age_at_hospitalization`: The patient's age in completed years at the time of the main
#'   encounter start.
#'
#' @details
#' Without a stored age, the function uses [etlutils::completedYears()] at admission.
#' A February 29 birthday falls on March 1 in non-leap years. If patients cannot have their age
#' determined (i.e., if `age_at_hospitalization` is `NA`), a warning is issued, and those
#' records are printed for review. The `processing_exclusion_reason` column is updated to
#' indicate these cases: "patient_without_determined_age". Similarly, if any patients have
#' an implausible age (<= 0 or > 120), a warning is issued, and those records are printed
#' for review. The `processing_exclusion_reason` column is updated to indicate these cases:
#' "patient_with_implausible_age". If any patients are underage (< 18 years), the
#' `processing_exclusion_reason` column is updated to indicate these cases: "patient_underage".
#'
#' @importFrom dplyr mutate case_when if_else
#' @export
calculateAge <- function(merged_table_with_MainEncPeriodStart,
                         main_enc_period_start = main_enc_period_start,
                         pat_birthdate = pat_birthdate,
                         age_at_admission = NA) {
  columns <- colnames(merged_table_with_MainEncPeriodStart)

  # if age at admission is defined and it exists as column in the database,
  # use this directly instead of calculating it from birthdate and main_enc_period_start
  if (!is.na(age_at_admission) && age_at_admission %in% columns) {
    merged_table_with_age <- merged_table_with_MainEncPeriodStart |>
      dplyr::mutate(age_at_hospitalization = !!dplyr::sym(age_at_admission)) |>
      dplyr::relocate(age_at_hospitalization, .after = {{ pat_birthdate }}) |>
      dplyr::select(-{{ pat_birthdate }}) |>
      dplyr::distinct()
  } else {
    merged_table_with_age <- merged_table_with_MainEncPeriodStart |>
      dplyr::mutate(age_at_hospitalization = etlutils::completedYears(
        etlutils::as.DateWithTimezone({{ pat_birthdate }}, format = "%Y-%m-%d"),
        etlutils::as.DateWithTimezone({{ main_enc_period_start }})
      )) |>
      dplyr::relocate(age_at_hospitalization, .after = {{ pat_birthdate }}) |>
      dplyr::select(-{{ pat_birthdate }}) |>
      dplyr::distinct()
  }
  if (any(is.na(merged_table_with_age$age_at_hospitalization))) {
    warning("Some patients have no determined age_at_hospitalization.
            Please check the data.")
    merged_table_with_age <- merged_table_with_age |>
      dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
        is.na(age_at_hospitalization),
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "patient_without_determined_age",
          level = "main_encounter",
          type = "data_issues"
        ),
        processing_exclusion_reason
      ))
    print(merged_table_with_age |>
      dplyr::filter(is.na(age_at_hospitalization)), width = 1000)
  }

  if (any(merged_table_with_age$age_at_hospitalization <= 0 | merged_table_with_age$age_at_hospitalization > 120,
    na.rm = TRUE
  )) {
    warning("Some patients have a implausible age_at_hospitalization (<= 0 or > 120).
            Please check the data.")
    merged_table_with_age <- merged_table_with_age |>
      dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
        !is.na(age_at_hospitalization) &
          (age_at_hospitalization <= 0 | age_at_hospitalization > 120) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "patient_with_implausible_age",
            level = "main_encounter",
            type = "data_issues"
          ),
        TRUE ~ processing_exclusion_reason
      ))
    print(merged_table_with_age |>
      dplyr::filter(age_at_hospitalization <= 0 | age_at_hospitalization > 120), width = 1000)
  }

  if (any(merged_table_with_age$age_at_hospitalization < 18, na.rm = TRUE)) {
    merged_table_with_age <- merged_table_with_age |>
      dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
        !is.na(age_at_hospitalization) &
          age_at_hospitalization < 18 ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "patient_underage",
            level = "main_encounter",
            type = "not_in_inclusion_criteria"
          ),
        TRUE ~ processing_exclusion_reason
      ))
  }

  return(merged_table_with_age)
}

#------------------------------------------------------------------------------#
#' Tag Ambulant Encounters in the Processing Exclusion Reason
#'
#' This function marks ambulant encounters by appending a structured
#' processing exclusion reason to the \code{processing_exclusion_reason}
#' column for encounters with class code \code{"AMB"}.
#'
#' The tagging uses \code{\link{addProcessingExclusionReason}} to ensure
#' consistent formatting and to avoid duplicate entries.
#'
#' @param merged_table A data frame containing encounter-level data.
#'   It must include the columns \code{enc_class_code} and
#'   \code{processing_exclusion_reason}.
#'
#' @return
#' A data frame identical to \code{merged_table}, but with
#' \code{processing_exclusion_reason} updated for ambulant encounters.
#'
#' @details
#' For rows where \code{enc_class_code == "AMB"}, the following exclusion
#' reason entry is added:
#'
#' \code{ambulant_encounter|sub_encounter|not_in_inclusion_criteria}
#'
#' If this exclusion reason already exists, it is not added again.
#' Non-ambulant encounters are returned unchanged.
#'
#' @seealso
#' \code{\link{addProcessingExclusionReason}}
#'
#' @importFrom dplyr mutate case_when
#'
#' @export
tagAmbulantEncounters <- function(merged_table) {
  merged_table_with_ambulant_tag <- merged_table |>
    dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
      enc_class_code == "AMB" ~
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "ambulant_encounter",
          level = "sub_encounter",
          type = "not_in_inclusion_criteria"
        ),
      TRUE ~ processing_exclusion_reason
    ))
  return(merged_table_with_ambulant_tag)
}

#------------------------------------------------------------------------------#
#' Tag Kontaktarten That Do Not Represent Inpatient Encounters
#'
#' This function identifies encounters whose \code{enc_type_code_Kontaktart}
#' denotes a contact type that should not be considered an inpatient encounter
#' and appends a structured processing exclusion reason accordingly.
#'
#' The tagging is performed using \code{\link{addProcessingExclusionReason}}
#' to ensure consistent formatting and to prevent duplicate entries.
#'
#' @param merged_table A data frame containing encounter-level data.
#'   It must include the columns \code{enc_type_code_Kontaktart} and
#'   \code{processing_exclusion_reason}.
#'
#' @return
#' A data frame identical to \code{merged_table}, but with
#' \code{processing_exclusion_reason} updated for encounters whose
#' Kontaktart denotes no inpatient encounter.
#'
#' @details
#' The following Kontaktart codes are interpreted as *not* representing
#' inpatient encounters:
#' \itemize{
#'   \item \code{"vorstationaer"}
#'   \item \code{"nachstationaer"}
#'   \item \code{"ub"}
#'   \item \code{"konsil"}
#'   \item \code{"operation"}
#' }
#'
#' For affected rows, the following entry is added to
#' \code{processing_exclusion_reason}:
#'
#' \code{kontaktart_denoting_no_inpatient_encounter|sub_encounter|not_in_inclusion_criteria}
#'
#' If the entry already exists, it is not duplicated.
#' Rows with other Kontaktart codes remain unchanged.
#'
#' @seealso
#' \code{\link{addProcessingExclusionReason}}
#'
#' @importFrom dplyr mutate case_when
#'
#' @export
tagKontaktartDenotingNoInpatientEncounter <- function(merged_table) {
  kontaktarten_denoting_no_inpatient_encounter <- c(
    "vorstationaer", "nachstationaer",
    "ub", "konsil", "operation"
  )

  merged_table_with_kontaktart_tag <- merged_table |>
    dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
      enc_type_code_Kontaktart %in% kontaktarten_denoting_no_inpatient_encounter ~
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "kontaktart_denoting_no_inpatient_encounter",
          level = "sub_encounter",
          type = "not_in_inclusion_criteria"
        ),
      TRUE ~ processing_exclusion_reason
    ))
  return(merged_table_with_kontaktart_tag)
}

#------------------------------------------------------------------------------#

#' Add Ward Name to Patient Encounters
#'
#' This function adds ward names to a table of patient encounters by merging it with a table that
#' provides ward names for each patient and encounter.
#' It ensures ward names are placed after the `curated_enc_period_end` column and removes duplicate rows.
#'
#' @param merged_table_with_main_enc A data frame containing patient encounters. Must include
#' `enc_id`, `pat_id`,`curated_enc_period_end` and encounter type/class columns.
#' @param pids_per_ward_table A data frame containing ward names along with corresponding patient
#' and encounter IDs of the "Versogungsstellenkontakt". Must include `ward_name`, `patient_id`, and
#' `encounter_id`.
#'
#' @return A data frame similar to the input `merged_table_with_main_enc`, but with the `ward_name`
#' column added and located after the `curated_enc_period_end` column. Duplicate rows in the output are
#' removed.
#'
#' @details
#' The function performs a left join between `merged_table_with_main_enc` and `pids_per_ward_table`
#' based on patient and encounter IDs. It uses the `enc_id` and `pat_id` from the encounter_table
#' to match with `encounter_id` and `patient_id` in the pids_per_ward_table.
#' it ensures that ward names are added only to 'Versorgungsstellenkontakten'.
#' It relocates the `ward_name` column to directly follow
#' `curated_enc_period_end`, ensuring that the returned table is free of duplicate rows.
#'
#' @seealso
#' \code{\link[dplyr]{left_join}}, \code{\link[dplyr]{relocate}}, \code{\link[dplyr]{distinct}}
#'
#' @importFrom dplyr left_join select relocate distinct case_when
#' @export
addWardName <- function(merged_table_with_main_enc, pids_per_ward_table) {
  merged_table_with_ward <- merged_table_with_main_enc |>
    dplyr::left_join(
      pids_per_ward_table |>
        dplyr::select(ward_name, patient_id, encounter_id),
      by = c("enc_id" = "encounter_id", "pat_id" = "patient_id")
    ) |>
    dplyr::mutate(ward_name = dplyr::case_when(
      enc_type_code_Kontaktebene == "versorgungsstellenkontakt" ~
        ward_name, TRUE ~ NA_character_
    )) |>
    dplyr::relocate(ward_name, .after = curated_enc_period_end) |>
    dplyr::distinct()
  return(merged_table_with_ward)
}

#------------------------------------------------------------------------------#
#' Add Record Merged Table
#'
#' This function adds a `record_id` to each row in a given merged table by joining it with a
#' patient front-end data table. It ensures that each patient entry in the merged table is
#' complemented with its corresponding `record_id` from the patient data when available.
#'
#' @param merged_table_with_ward A dataframe that includes patient and encounter information, likely
#' merged with ward data. It should have columns that can be used to identify patients.
#' @param patient_fe_table A dataframe containing patient front-end data, including columns
#' `pat_id`, and `record_id`.
#'
#' @return A dataframe identical to `merged_table_with_ward` but with an additional
#' `record_id` column, which is relocated immediately after `pat_id`.
#'
#' @details
#' The function performs a left join on `merged_table_with_ward` using `pat_id` from the merged
#' table and matches it with `pat_id` from `patient_fe_table`. This adds the `record_id` to the
#' merged table, providing a unique identification feature that can be crucial for subsequent
#' analyses or data organization tasks. If any patients in the merged table do not have a matching
#' `record_id` in the patient front-end table, a warning is issued, and those records are printed
#' for review. The `processing_exclusion_reason` column is updated to indicate these cases:
#' "patient_without_matching_record_id_in_fe".
#'
#' @importFrom dplyr left_join select relocate if_else
#' @export
addRecordId <- function(merged_table_with_ward, patient_fe_table) {
  merged_table_with_record_id <- merged_table_with_ward |>
    dplyr::left_join(
      patient_fe_table |>
        dplyr::select(pat_id, record_id),
      by = c("pat_id" = "pat_id")
    ) |>
    dplyr::relocate(record_id, .after = pat_id) |>
    dplyr::distinct()

  if (any(is.na(merged_table_with_record_id$record_id))) {
    warning("Some patients in the database have no matching record id in the frontend patient_fe datatable.
            Please check the data.")
    merged_table_with_record_id <- merged_table_with_record_id |>
      dplyr::mutate(processing_exclusion_reason = dplyr::if_else(
        is.na(record_id),
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "patient_without_matching_record_id_in_fe",
          level = "patient",
          type = "linkage_issues"
        ),
        processing_exclusion_reason
      ))
    print(merged_table_with_record_id |>
      dplyr::filter(is.na(record_id)), width = 1000)
  }

  return(merged_table_with_record_id)
}

#------------------------------------------------------------------------------#
#' Merge Fall ID and Studienphase into Merged Table
#'
#' This function enriches a merged dataset with additional information from a front-end fall data
#' table. It performs a left join to append the cis Fall ID (`fall_id`) and study phase
#' (`fall_studienphase`) based on multiple matching keys, and renames the resulting columns for
#' clarity.
#'
#' @param merged_table_with_record_id A data frame or tibble that must contain the following columns:
#'   `record_id`, `main_enc_id`, `pat_id`, `ward_name`, `main_enc_period_start`, and `enc_identifier_value`.
#' @param fall_fe_table A data frame or tibble returned by [getFallFeData()], which includes:
#'   `record_id`, `fall_fhir_enc_id`, `fall_pat_id`, `fall_id`, `fall_studienphase`, `fall_station`,
#'   and `fall_aufn_dat`.
#'
#' @return A data frame identical to `merged_table_with_record_id`, but with two additional columns:
#'   \item{`fall_id_cis`}{cis Fall ID, renamed from `fall_id`}
#'   \item{`studienphase`}{Study phase, renamed from `fall_studienphase`}
#' The new columns are relocated for readability: `fall_id_cis` is placed after `enc_identifier_value`,
#' and `studienphase` is placed after `ward_name`.
#'
#' @details
#' The function joins the datasets using a composite key made up of:
#' \itemize{
#'   \item `record_id`
#'   \item `main_enc_id` = `fall_fhir_enc_id`
#'   \item `pat_id` = `fall_pat_id`
#'   \item `ward_name` = `fall_station`
#'   \item `main_enc_period_start` = `fall_aufn_dat`
#' }
#' After the join, the function renames and relocates the relevant columns, and ensures uniqueness
#' using `distinct()`. If any INTERPOLAR ward encounters lack a matching record in the
#' `fall_fe_table`, a warning is issued, and those records are printed for review. The
#' `processing_exclusion_reason` column is updated to indicate these cases: "encounter_without_matching_fall_fe_record".
#' Note: fall_studienphase is currently not used in the analysis, therefore it is commented out.
#' Note: the functions is currently not used. maybe remove completely later.
#'
#'
#' @importFrom dplyr left_join select rename relocate distinct case_when
#' @export
addFallIdAndStudienphase <- function(merged_table_with_record_id, fall_fe_table) {
  merged_table_with_fall_id_and_studienphase <- merged_table_with_record_id |>
    dplyr::left_join(
      fall_fe_table,
      by = c(
        "record_id" = "record_id", "main_enc_id" = "fall_fhir_enc_id",
        "pat_id" = "fall_pat_id", "ward_name" = "fall_station",
        "main_enc_period_start" = "fall_aufn_dat"
      )
    ) |>
    dplyr::rename(
      fall_id_cis = fall_id # ,
      # studienphase = fall_studienphase
    ) |>
    dplyr::relocate(fall_id_cis, .after = enc_identifier_value) |>
    # dplyr::relocate(studienphase, .after = ward_name) |>
    dplyr::distinct()

  if (any(merged_table_with_fall_id_and_studienphase$enc_type_code_Kontaktebene == "versorgungsstellenkontakt" &
    !is.na(merged_table_with_fall_id_and_studienphase$ward_name) &
    is.na(merged_table_with_fall_id_and_studienphase$fall_id_cis))) {
    warning("Some INTERPOLAR-ward-encounters in the database have no matching record (CIS-identifier) in the
            frontend fall_fe datatable. Please check the data.")
    merged_table_with_fall_id_and_studienphase <- merged_table_with_fall_id_and_studienphase |>
      dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
        enc_type_code_Kontaktebene == "versorgungsstellenkontakt" & !is.na(ward_name) &
          is.na(fall_id_cis) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "encounter_without_matching_fall_fe_record",
            level = "main_encounter",
            type = "linkage_issues"
          ),
        TRUE ~ processing_exclusion_reason
      ))
    print(merged_table_with_fall_id_and_studienphase |>
      dplyr::filter(enc_type_code_Kontaktebene == "versorgungsstellenkontakt" & !is.na(ward_name) &
        is.na(fall_id_cis)), width = 1000)
  }

  return(merged_table_with_fall_id_and_studienphase)
}

#------------------------------------------------------------------------------#

#' Merge Patient Front-End and Fall Front-End Tables
#'
#' This function merges patient front-end (`patient_fe_table`) and case-level front-end
#' (`fall_fe_table`) data based on shared identifiers (`record_id` and `pat_id`).
#' The goal is to enrich the patient-level data with associated case-level details.
#'
#' @param patient_fe_table A data frame containing front-end patient data, including
#'   at least `record_id`, `pat_id`.
#'
#' @param fall_fe_table A data frame containing front-end fall/case data, including
#'   at least `record_id`, `fall_pat_id`, `fall_fhir_enc_id`, `fall_id`, `fall_studienphase`,
#'   `fall_station`, and `fall_aufn_dat`.
#'
#' @return A merged data frame with the selected columns from both input tables.
#'
#' @details
#' The merge operation:
#' - Performs a left join using `record_id` and `pat_id` (matched to `fall_pat_id`),
#' - Removes duplicate rows after the merge.
#'
#' This is useful for linking case trajectories from the FE system with individual
#' patient-level data in analytical workflows.
#'
#'
#' @importFrom dplyr left_join select distinct
#' @export
mergePatFeFallFe <- function(patient_fe_table, fall_fe_table) {
  frontend_table <- patient_fe_table |>
    dplyr::left_join(
      fall_fe_table,
      by = c(
        "pat_id" = "fall_pat_id",
        "record_id"
      )
    ) |>
    dplyr::distinct() |>
    dplyr::rename(
      fall_id_cis = fall_id,
      fall_fhir_main_enc_id = fall_fhir_enc_id
    )
  return(frontend_table)
}


#------------------------------------------------------------------------------#

# Include FHIR-only ward assignments and named frontend wards without a dated FHIR contact.
medaContactHistory <- function(cases, encounters) {
  case_keys <- cases |>
    dplyr::distinct(record_id, fall_id_cis, pat_id, fall_fhir_main_enc_id)
  contacts <- encounters |>
    dplyr::filter(enc_type_code_Kontaktebene == "versorgungsstellenkontakt") |>
    dplyr::distinct(
      pat_id,
      fall_fhir_main_enc_id = main_enc_id, fall_station = ward_name,
      enc_id, enc_period_start, curated_enc_period_end
    ) |>
    dplyr::inner_join(case_keys, by = c("pat_id", "fall_fhir_main_enc_id"), na_matches = "never", relationship = "many-to-many")
  case_wards <- cases |>
    dplyr::filter(!is.na(fall_station), fall_station != "") |>
    dplyr::distinct(record_id, fall_id_cis, pat_id, fall_fhir_main_enc_id, fall_station)
  wards <- etlutils::extractVariablesListValues("PHASES_WARD", "ward_name")
  contacts |>
    dplyr::bind_rows(dplyr::anti_join(case_wards, contacts, by = names(case_wards))) |>
    dplyr::mutate(
      excluded = !is.na(fall_station) & fall_station != "" & !fall_station %in% wards,
      has_excluded_ward = any(excluded),
      only_contact = dplyr::n() == 1L & !is.na(enc_id) & fall_station %in% wards,
      .by = c(record_id, fall_id_cis)
    )
}

# Decide before removing excluded wards. Unknown interval boundaries cannot prove a unique match.
classifyMedaContacts <- function(medas, history) {
  history <- dplyr::filter(history, has_excluded_ward | only_contact)
  medas |>
    dplyr::distinct(record_id, fall_meda_id, meda_id, meda_dat, medikationsanalyse_complete) |>
    dplyr::mutate(
      sole_undated_complete = dplyr::n_distinct(meda_id) == 1L & all(is.na(meda_dat)) &
        all(medikationsanalyse_complete %in% "Complete"),
      .by = c(record_id, fall_meda_id)
    ) |>
    dplyr::inner_join(
      history,
      by = c("record_id", "fall_meda_id" = "fall_id_cis"),
      relationship = "many-to-many", na_matches = "never"
    ) |>
    dplyr::filter(has_excluded_ward | (only_contact & sole_undated_complete)) |>
    dplyr::mutate(
      matches = dplyr::between(meda_dat, enc_period_start, curated_enc_period_end),
      possible = is.na(matches) | matches
    ) |>
    dplyr::summarise(
      single_contact_undated = all(only_contact),
      excluded_ward_possible = any(excluded & possible),
      excluded_meda = any(matches %in% TRUE) & all(excluded[possible]),
      unique_contact = single_contact_undated | (sum(possible) == 1L & any(matches %in% TRUE)),
      enc_id = if (unique_contact) dplyr::first(enc_id[possible]) else NA_character_,
      fall_station = if (unique_contact) dplyr::first(fall_station[possible]) else NA_character_,
      .by = c(record_id, fall_meda_id, meda_id)
    )
}

#' Add Medication Analysis Data to Front-End Data
#'
#' Merges medication analysis front-end data into a merged patient and fall
#' front-end dataset. The linkage strategy depends on whether patients have
#' multiple main encounters and whether main encounters span multiple wards.
#'
#' @param merged_fe_pat_fall_table_with_enc_id A data frame containing merged
#'   patient and fall front-end data enriched with encounter information.
#' @param contact_history Optional ward contacts from before the reporting cohort filter.
#' @param medikationsanalyse_fe_table A data frame containing medication
#'   analysis front-end data, including medication analysis identifiers,
#'   dates, and fall identifiers.
#'
#' @return A data frame containing the merged patient, fall, encounter, and
#'   medication analysis data. Medication analysis records that cannot be
#'   linked to an existing front-end row are retained and annotated with
#'   an appropriate `processing_exclusion_reason`.
#'
#' @details
#' The function applies different medication analysis linkage strategies
#' according to the encounter and ward structure:
#'
#' \enumerate{
#'   \item For patients with one main encounter and one ward, medication
#'   analyses are linked using `record_id` and the case reference.
#'   \item For patients with multiple main encounters but one ward,
#'   medication analyses are linked using `record_id` and `fall_meda_id`.
#'   \item For patients with one main encounter and multiple wards,
#'   medication analyses are linked using `record_id`, the case reference,
#'   and the medication analysis date within the corresponding ward stay period.
#'   \item For patients with multiple main encounters and multiple wards,
#'   medication analyses are linked using `record_id`, `fall_meda_id`,
#'   and the medication analysis date within the corresponding ward stay
#'   period.
#' }
#'
#' A missing case reference can be inferred when there was one main encounter
#' before ward filtering.
#'
#' Medication analyses with zero or multiple ward contacts are retained once
#' without a ward assignment. Depending
#' on the available linkage information, appropriate processing exclusion
#' reasons are assigned for missing fall identifiers, missing medication
#' analysis dates, or missing ward stay period information.
#'
#' Duplicate rows are removed throughout the processing steps and from the
#' final result.
#'
#' @importFrom dplyr anti_join arrange bind_rows between case_when distinct filter left_join mutate select
#'
#' @export
addMedaData <- function(merged_fe_pat_fall_table_with_enc_id, medikationsanalyse_fe_table, contact_history = NULL) {
  # Only infer a missing case reference when the patient had one case before ward filtering.
  single_case_keys <- merged_fe_pat_fall_table_with_enc_id |>
    dplyr::filter(
      !multiple_main_encounters_per_patient, !is.na(record_id), !is.na(fall_fhir_main_enc_id)
    ) |>
    dplyr::distinct(record_id, fall_meda_id = fall_id_cis) |>
    dplyr::filter(dplyr::n() == 1L, .by = record_id)
  single_case_medas <- medikationsanalyse_fe_table |>
    dplyr::filter(is.na(fall_meda_id)) |>
    dplyr::select(-fall_meda_id) |>
    dplyr::inner_join(single_case_keys, by = "record_id", na_matches = "never") |>
    dplyr::bind_rows(dplyr::filter(medikationsanalyse_fe_table, !is.na(fall_meda_id))) |>
    dplyr::distinct()

  # Keep the existing linkage scenarios for cases outside the historical contact decision.
  all_case_medas <- single_case_medas
  regular_medas <- medikationsanalyse_fe_table
  if (!is.null(contact_history)) {
    decisions <- classifyMedaContacts(single_case_medas, contact_history)
    regular_medas <- dplyr::anti_join(medikationsanalyse_fe_table, decisions, by = c("record_id", "meda_id"))
    single_case_medas <- dplyr::anti_join(single_case_medas, decisions, by = c("record_id", "meda_id"))
  }
  meda_with_date <- dplyr::filter(regular_medas, !is.na(meda_dat)) |> dplyr::distinct()

  one_encounter_one_ward <- merged_fe_pat_fall_table_with_enc_id |>
    dplyr::filter(multiple_main_encounters_per_patient == FALSE &
      multiple_wards_per_main_encounter == FALSE) |>
    dplyr::left_join(
      single_case_medas,
      by = c("record_id", "fall_id_cis" = "fall_meda_id")
    ) |>
    dplyr::mutate(
      processing_exclusion_reason = dplyr::case_when(
        !is.na(meda_id) & is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "missing_meda_dat",
            level = "sub_encounter",
            type = "linkage_issues"
          ),
        TRUE ~ processing_exclusion_reason
      )
    ) |>
    dplyr::distinct()

  multiple_encounters_one_ward <- merged_fe_pat_fall_table_with_enc_id |>
    dplyr::filter(multiple_main_encounters_per_patient == TRUE &
      multiple_wards_per_main_encounter == FALSE) |>
    # use assigment depending on record_id and fall_meda_id
    dplyr::left_join(
      regular_medas |>
        dplyr::distinct(),
      by = c(
        "record_id",
        "fall_id_cis" = "fall_meda_id"
      ),
      na_matches = "never"
    ) |>
    dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
      is.na(fall_id_cis) ~ addProcessingExclusionReason(
        existing = processing_exclusion_reason,
        reason = "missing_fall_id_in_fall_fe",
        level = "sub_encounter",
        type = "linkage_issues"
      ),
      !is.na(fall_id_cis) & !is.na(meda_id) & is.na(meda_dat) ~
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "missing_meda_dat",
          level = "sub_encounter",
          type = "linkage_issues"
        ),
      TRUE ~ processing_exclusion_reason
    )) |>
    dplyr::distinct()

  one_encounter_multiple_wards <- merged_fe_pat_fall_table_with_enc_id |>
    dplyr::filter(multiple_main_encounters_per_patient == FALSE &
      multiple_wards_per_main_encounter == TRUE) |>
    dplyr::left_join(
      single_case_medas |>
        dplyr::filter(!is.na(meda_dat)),
      by = dplyr::join_by(
        record_id == record_id,
        fall_id_cis == fall_meda_id,
        dplyr::between(
          y$meda_dat,
          x$enc_period_start,
          x$curated_enc_period_end
        )
      )
    ) |>
    dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
      is.na(enc_id) ~ addProcessingExclusionReason(
        existing = processing_exclusion_reason,
        reason = "no_matching_Versorgungsstellenkontakt_enc_id_for_ward",
        level = "sub_encounter",
        type = "linkage_issues"
      ),
      !is.na(enc_id) & (is.na(enc_period_start) | is.na(curated_enc_period_end)) ~ addProcessingExclusionReason(
        existing = processing_exclusion_reason,
        reason = "missing_Versorgungsstellenkontakt_start_or_end_date",
        level = "sub_encounter",
        type = "linkage_issues"
      ),
      TRUE ~ processing_exclusion_reason
    )) |>
    dplyr::distinct()

  multiple_encounters_multiple_wards <- merged_fe_pat_fall_table_with_enc_id |>
    dplyr::filter(multiple_main_encounters_per_patient == TRUE &
      multiple_wards_per_main_encounter == TRUE) |>
    # use assignment depending on record_id  and fall_meda_id and linking medication analysis date
    # to ward stay period
    dplyr::left_join(
      meda_with_date,
      by = dplyr::join_by(
        record_id == record_id,
        fall_id_cis == fall_meda_id,
        dplyr::between(
          y$meda_dat,
          x$enc_period_start,
          x$curated_enc_period_end
        )
      ),
      na_matches = "never"
    ) |>
    dplyr::mutate(processing_exclusion_reason = dplyr::case_when(
      is.na(fall_id_cis) ~ addProcessingExclusionReason(
        existing = processing_exclusion_reason,
        reason = "missing_fall_id_in_fall_fe",
        level = "sub_encounter",
        type = "linkage_issues"
      ),
      !is.na(fall_id_cis) & is.na(enc_id) ~ addProcessingExclusionReason(
        existing = processing_exclusion_reason,
        reason = "no_matching_Versorgungsstellenkontakt_enc_id_for_ward",
        level = "sub_encounter",
        type = "linkage_issues"
      ),
      !is.na(fall_id_cis) & !is.na(enc_id) & (is.na(enc_period_start) | is.na(curated_enc_period_end)) ~
        addProcessingExclusionReason(
          existing = processing_exclusion_reason,
          reason = "missing_Versorgungsstellenkontakt_start_or_end_date",
          level = "sub_encounter",
          type = "linkage_issues"
        ),
      TRUE ~ processing_exclusion_reason
    )) |>
    dplyr::distinct()

  # merge all four scenarios back together
  merged_fe_pat_fall_meda_table <- one_encounter_one_ward |>
    rbind(multiple_encounters_one_ward) |>
    rbind(one_encounter_multiple_wards) |>
    rbind(multiple_encounters_multiple_wards) |>
    dplyr::distinct()

  if (!is.null(contact_history)) {
    strict_links <- decisions |>
      dplyr::filter(!excluded_meda, !is.na(enc_id), !is.na(fall_station)) |>
      dplyr::inner_join(all_case_medas, by = c("record_id", "fall_meda_id", "meda_id")) |>
      dplyr::inner_join(
        merged_fe_pat_fall_table_with_enc_id,
        by = c("record_id", "fall_meda_id" = "fall_id_cis", "enc_id", "fall_station"),
        na_matches = "never"
      ) |>
      dplyr::rename(fall_id_cis = fall_meda_id) |>
      dplyr::select(-excluded_meda, -unique_contact, -excluded_ward_possible)
    merged_fe_pat_fall_meda_table <- dplyr::bind_rows(merged_fe_pat_fall_meda_table, strict_links)
    medikationsanalyse_fe_table <- medikationsanalyse_fe_table |>
      dplyr::anti_join(dplyr::filter(decisions, excluded_meda), by = c("record_id", "meda_id"))
  }

  ambiguous_medas <- findAmbiguousWardLinks(merged_fe_pat_fall_meda_table, "meda_id")
  ambiguous_links <- dplyr::semi_join(merged_fe_pat_fall_meda_table, ambiguous_medas, by = c("record_id", "meda_id"))
  # On repeated stays on one ward, use the date only when it identifies a single contact.
  dated_links <- ambiguous_links |>
    dplyr::group_by(record_id, meda_id) |>
    dplyr::filter(
      dplyr::n_distinct(fall_fhir_main_enc_id, fall_station, meda_dat) == 1L,
      !is.na(fall_fhir_main_enc_id), !is.na(fall_station), !is.na(meda_dat), all(!is.na(enc_id))
    ) |>
    dplyr::mutate(in_contact = dplyr::between(meda_dat, enc_period_start, curated_enc_period_end)) |>
    dplyr::filter(is.na(in_contact) | in_contact) |>
    dplyr::filter(dplyr::n_distinct(enc_id) == 1L, in_contact) |>
    dplyr::ungroup() |>
    dplyr::select(-in_contact)
  meda_links <- merged_fe_pat_fall_meda_table |>
    dplyr::filter(!is.na(fall_station)) |>
    dplyr::anti_join(ambiguous_medas, by = c("record_id", "meda_id"))

  merged_fe_pat_fall_meda_table <- meda_links |>
    dplyr::bind_rows(
      dated_links,
      merged_fe_pat_fall_meda_table |>
        dplyr::filter(is.na(fall_station)) |>
        dplyr::bind_rows(dplyr::anti_join(ambiguous_links, dated_links, by = c("record_id", "meda_id", "enc_id"))) |>
        dplyr::select(-dplyr::any_of(setdiff(names(medikationsanalyse_fe_table), "record_id")))
    ) |>
    dplyr::distinct()

  # Check for unmatched medication analysis entries
  unmatched_medas <- medikationsanalyse_fe_table |>
    dplyr::anti_join(
      merged_fe_pat_fall_meda_table |>
        dplyr::filter(!is.na(meda_id)) |>
        dplyr::distinct(record_id, meda_id),
      by = c("record_id", "meda_id"),
      na_matches = "never"
    )

  meda_context <- merged_fe_pat_fall_table_with_enc_id |>
    dplyr::distinct(
      record_id, fall_id_cis, multiple_main_encounters_per_patient,
      multiple_wards_per_main_encounter, processing_exclusion_reason
    )
  unmatched_medas_with_fall_meda_id <- unmatched_medas |>
    dplyr::filter(!is.na(fall_meda_id)) |>
    dplyr::left_join(
      meda_context,
      by = c("record_id", "fall_meda_id" = "fall_id_cis"),
      na_matches = "never",
      relationship = "many-to-many"
    ) |>
    dplyr::rename(fall_id_cis = fall_meda_id)

  unmatched_medas_without_fall_meda_id <- unmatched_medas |>
    dplyr::filter(is.na(fall_meda_id)) |>
    dplyr::select(-fall_meda_id) |>
    dplyr::left_join(
      meda_context |>
        dplyr::select(-fall_id_cis) |>
        dplyr::distinct(),
      by = "record_id",
      na_matches = "never",
      relationship = "many-to-many"
    )

  unmatched_medas_to_add <- dplyr::bind_rows(
    unmatched_medas_with_fall_meda_id,
    unmatched_medas_without_fall_meda_id
  )
  if (!is.null(contact_history)) {
    unmatched_medas_to_add <- unmatched_medas_to_add |>
      dplyr::left_join(dplyr::select(decisions, record_id, meda_id, excluded_ward_possible), by = c("record_id", "meda_id"))
  } else {
    unmatched_medas_to_add <- dplyr::mutate(unmatched_medas_to_add, excluded_ward_possible = FALSE)
  }
  unmatched_medas_to_add <- unmatched_medas_to_add |>
    dplyr::mutate(
      processing_exclusion_reason = dplyr::case_when(
        # With an excluded alternative, retain the case reason; the unresolved ward is flagged below.
        excluded_ward_possible %in% TRUE ~ processing_exclusion_reason,
        # Multiple encounters + multiple wards:
        # both fall_meda_id and meda_dat are needed.
        multiple_main_encounters_per_patient == TRUE &
          multiple_wards_per_main_encounter == TRUE &
          !is.na(fall_id_cis) &
          is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "missing_meda_dat",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        # Multiple encounters + multiple wards:
        # neither fall nor ward could be determined.
        multiple_main_encounters_per_patient == TRUE &
          multiple_wards_per_main_encounter == TRUE &
          is.na(fall_id_cis) &
          is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "missing_fall_meda_id_and_meda_dat",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        multiple_main_encounters_per_patient == TRUE &
          multiple_wards_per_main_encounter == TRUE &
          !is.na(fall_id_cis) &
          !is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "no_matching_ward_stay_period_information",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        # Multiple encounters + multiple wards:
        # fall_meda_id is required to identify the fall.
        multiple_main_encounters_per_patient == TRUE &
          multiple_wards_per_main_encounter == TRUE &
          is.na(fall_id_cis) &
          !is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "missing_fall_meda_id",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        # Multiple encounters + one ward:
        # fall_meda_id is required to identify the correct fall.
        multiple_main_encounters_per_patient == TRUE &
          multiple_wards_per_main_encounter == FALSE &
          is.na(fall_id_cis) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "missing_fall_meda_id",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        # One encounter + multiple wards:
        # no fall_meda_id is needed, but meda_dat is required to determine
        # which ward the MDA belongs to.
        multiple_main_encounters_per_patient == FALSE &
          multiple_wards_per_main_encounter == TRUE &
          is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "missing_meda_dat",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        # If the date exists but no ward could be matched, this means
        # that the date did not fall into any ward period.
        multiple_main_encounters_per_patient == FALSE &
          multiple_wards_per_main_encounter == TRUE &
          !is.na(meda_dat) ~
          addProcessingExclusionReason(
            existing = processing_exclusion_reason,
            reason = "no_matching_ward_stay_period_information",
            level = "sub_encounter",
            type = "linkage_issues"
          ),

        TRUE ~ processing_exclusion_reason
      )
    ) |>
    dplyr::distinct()

  unresolved_reasons <- unmatched_medas_to_add |>
    dplyr::summarise(
      processing_exclusion_reason = dplyr::first(
        processing_exclusion_reason[!is.na(processing_exclusion_reason)]
      ),
      .by = c(record_id, meda_id)
    )

  # Preserve a known reporting case independently of the unresolved ward contact.
  case_context <- reportingCaseContext(merged_fe_pat_fall_table_with_enc_id, "fall_id_cis") |>
    dplyr::rename(fall_meda_id = fall_id_cis)
  unresolved_case_context <- all_case_medas |>
    dplyr::select(record_id, meda_id, fall_meda_id) |>
    dplyr::distinct() |>
    dplyr::filter(dplyr::n() == 1L, .by = c(record_id, meda_id)) |>
    dplyr::inner_join(case_context, by = c("record_id", "fall_meda_id"), na_matches = "never") |>
    dplyr::rename(fall_id_cis = fall_meda_id)

  if (!is.null(contact_history)) {
    # Date-less mixed cases remain eligible for a hospital-period count; a ward stay is unproven.
    unresolved_case_context <- unresolved_case_context |>
      dplyr::left_join(
        dplyr::select(decisions, record_id, meda_id, excluded_ward_possible),
        by = c("record_id", "meda_id")
      )
  }

  unresolved_medas <- unmatched_medas |>
    dplyr::distinct(record_id, meda_id, .keep_all = TRUE) |>
    dplyr::select(-fall_meda_id) |>
    dplyr::left_join(unresolved_case_context, by = c("record_id", "meda_id"), na_matches = "never") |>
    dplyr::left_join(unresolved_reasons, by = c("record_id", "meda_id")) |>
    dplyr::left_join(
      dplyr::mutate(ambiguous_medas, ambiguous = TRUE),
      by = c("record_id", "meda_id")
    ) |>
    dplyr::mutate(
      processing_exclusion_reason = addProcessingExclusionReason(
        existing = processing_exclusion_reason,
        reason = dplyr::if_else(
          dplyr::coalesce(ambiguous, FALSE), "ambiguous_meda_ward_link", "unresolved_meda_ward_link"
        ),
        level = "sub_encounter",
        type = "linkage_issues"
      )
    ) |>
    dplyr::select(-ambiguous) |>
    dplyr::distinct()

  merged_fe_pat_fall_meda_table <- merged_fe_pat_fall_meda_table |>
    dplyr::bind_rows(unresolved_medas) |>
    dplyr::distinct()

  return(merged_fe_pat_fall_meda_table)
}

#------------------------------------------------------------------------------#
#' Add Encounter data of the Versorgungsstellenkontakt to Frontend patient and case data
#'
#' This function adds encounter-related information (including encounter ID and
#' period start and end dates) from a FHIR table to a merged frontend patient-fall data table.
#' It performs a left join based on patient ID, main encounter ID, and ward name
#' to combine the relevant columns, ensuring that only distinct rows are included
#' in the final dataset.
#'
#' @param merged_fe_pat_fall_table A data frame containing fall event data for
#'   patients, including patient ID, fall event details, and ward-related information.
#' @param FHIR_table_with_ward_name_and_record_id A data frame containing FHIR
#'   records (patient & encounter ressources) including encounter ID, main encounter ID, patient ID,
#'   and ward name, as well as encounter start and end periods.
#'
#' @return A data frame that contains the original fall event data with additional
#'   FHIR-sub-encounter-related columns, including `enc_id`, `enc_period_start`, and
#'   `curated_enc_period_end`.
#'
#' @details
#' This function performs a left join between the fall event data (`merged_fe_pat_fall_table`)
#' and a FHIR table (`FHIR_table_with_ward_name_and_record_id`). The join is done using
#' `pat_id`, `fall_fhir_main_enc_id`, and `fall_station` as keys. After joining,
#' the resulting data frame is de-duplicated (`distinct()`) and the encounter columns
#' (`enc_id`, `enc_period_start`, `curated_enc_period_end`) are relocated after the
#' `fall_aufn_dat` column for better organization.
#'
#' @note
#' The added information is specifically needed to match the correct medication analysis data
#' to the correct ward stay period via overlap with medication analysis date.
#' In that way multiple rows in fall_fe due to multiple wards per main encounter are handled correctly.
#' The ward name already linked to the input FHIR-data is originated from the `pids_per_ward_table` and only
#' added for the sub-encounter level Versorgungsstellenkontakt, which ensures the correct date assigments
#' per ward-stay.
#'
#' @importFrom dplyr left_join select distinct relocate join_by
#'
#' @export
addVersorgungsstellenkontaktToFeData <- function(merged_fe_pat_fall_table, FHIR_table_with_ward_name_and_record_id) {
  merged_fe_pat_fall_table_with_enc_id <- merged_fe_pat_fall_table |>
    dplyr::left_join(
      FHIR_table_with_ward_name_and_record_id |>
        dplyr::select(
          enc_id, main_enc_id, pat_id,
          enc_period_start,
          curated_enc_period_end, ward_name
        ) |>
        dplyr::distinct(),
      by = dplyr::join_by(
        pat_id == pat_id,
        fall_fhir_main_enc_id == main_enc_id,
        fall_station == ward_name,
      ),
      na_matches = "never"
    ) |>
    dplyr::distinct() |>
    dplyr::relocate(
      enc_id, enc_period_start, curated_enc_period_end,
      .after = fall_aufn_dat
    )
  return(merged_fe_pat_fall_table_with_enc_id)
}

#------------------------------------------------------------------------------#

#' Add MRP Documentation Data to Front-End Medication Analysis Data
#'
#' Merges MRP documentation and validation data into a merged patient,
#' fall, encounter, and medication analysis dataset. The linkage strategy
#' depends on whether a patient has one or multiple medication analyses.
#'
#' @param merged_fe_pat_fall_meda_table_with_enc_id A data frame containing
#'   merged patient, fall, encounter, ward, and medication analysis data.
#' @param mrp_dokumentation_validierung_fe_table A data frame containing
#'   MRP documentation and validation front-end data, including medication
#'   analysis and MRP identifiers.
#'
#' @return A data frame containing the input data enriched with matched MRP
#'   documentation data. MRP documentation entries that cannot be assigned
#'   to a medication analysis are retained where possible and annotated with
#'   an appropriate `processing_exclusion_reason`.
#'
#' @details
#' The function applies different linkage strategies depending on the number
#' of medication analyses associated with a patient:
#'
#' MRP documentation is linked using `record_id` and `mrp_meda_id`, matched to
#' `meda_id`. Missing, unmatched, and ambiguous references are retained once with a
#' linkage exclusion reason and without a ward assignment.
#'
#' @importFrom dplyr anti_join bind_rows distinct filter left_join mutate select
#'
#' @export
addMRPDokuData <- function(merged_fe_pat_fall_meda_table_with_enc_id,
                           mrp_dokumentation_validierung_fe_table) {
  mrp_source <- mrp_dokumentation_validierung_fe_table |>
    dplyr::filter(!is.na(mrp_id)) |>
    dplyr::distinct()
  linked <- merged_fe_pat_fall_meda_table_with_enc_id |>
    dplyr::left_join(
      mrp_source,
      by = c("record_id", "meda_id" = "mrp_meda_id"),
      na_matches = "never"
    ) |>
    dplyr::distinct()

  ambiguous_mrps <- findAmbiguousWardLinks(linked, "mrp_id")
  ambiguous_context <- linked |>
    dplyr::semi_join(ambiguous_mrps, by = c("record_id", "mrp_id")) |>
    reportingCaseContext("mrp_id")
  linked <- linked |>
    dplyr::anti_join(ambiguous_mrps, by = c("record_id", "mrp_id")) |>
    dplyr::bind_rows(
      linked |>
        dplyr::semi_join(ambiguous_mrps, by = c("record_id", "mrp_id")) |>
        dplyr::select(-dplyr::all_of(setdiff(names(mrp_source), c("record_id", "mrp_meda_id"))))
    ) |>
    dplyr::distinct()

  unresolved <- mrp_source |>
    dplyr::anti_join(linked, by = c("record_id", "mrp_id")) |>
    dplyr::left_join(
      dplyr::mutate(ambiguous_mrps, ambiguous = TRUE),
      by = c("record_id", "mrp_id")
    ) |>
    dplyr::left_join(ambiguous_context, by = c("record_id", "mrp_id"), na_matches = "never") |>
    dplyr::distinct(record_id, mrp_id, .keep_all = TRUE) |>
    dplyr::mutate(
      processing_exclusion_reason = addProcessingExclusionReason(
        existing = NA_character_,
        reason = dplyr::case_when(
          ambiguous ~ "ambiguous_mrp_ward_link",
          is.na(mrp_meda_id) ~ "missing_mrp_meda_id",
          TRUE ~ "unresolved_mrp_meda_id"
        ),
        level = "sub_encounter",
        type = "linkage_issues"
      )
    ) |>
    dplyr::select(-ambiguous)

  dplyr::bind_rows(linked, unresolved)
}

# Retain a common case across competing links without choosing a ward or patient by row order.
reportingCaseContext <- function(data, id) {
  data |>
    dplyr::select(
      record_id, dplyr::all_of(id), fall_fhir_main_enc_id,
      dplyr::any_of(c("pat_id", "fall_aufn_dat", "fall_ent_dat", "patient_complete", "fall_complete", "actual_fall_studienphase"))
    ) |>
    dplyr::distinct() |>
    dplyr::group_by(record_id, dplyr::across(dplyr::all_of(id))) |>
    dplyr::filter(dplyr::n_distinct(fall_fhir_main_enc_id) == 1L) |>
    dplyr::summarise(
      dplyr::across(dplyr::any_of(c("patient_complete", "fall_complete")), ~
        if ("Unverified" %in% .x) "Unverified" else dplyr::first(.x)),
      dplyr::across(-dplyr::any_of(c("patient_complete", "fall_complete")), ~
        if (dplyr::n_distinct(.x) == 1L) dplyr::first(.x) else .x[NA_integer_]),
      .groups = "drop"
    )
}

# Count distinct targets rather than joined rows, which can include multiple forms.
findAmbiguousWardLinks <- function(data, id) {
  data |>
    dplyr::filter(!is.na(.data[[id]]), !is.na(fall_station)) |>
    dplyr::select(record_id, dplyr::all_of(id), fall_fhir_main_enc_id, fall_station, enc_id) |>
    dplyr::distinct() |>
    dplyr::summarise(target_count = dplyr::n(), .by = c("record_id", dplyr::all_of(id))) |>
    dplyr::filter(target_count > 1L) |>
    dplyr::select(-target_count)
}

#' Add Retrospective MRP Evaluation Data with Matching Logic
#'
#' Merges retrospective MRP (medication-related problem) evaluation data into
#' a front-end dataset containing patient, fall, medication analysis, encounter,
#' and MRP documentation data. The function distinguishes between fully matching
#' retrospective records and partially matching records, applying different join
#' strategies.
#'
#' @param merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku A data frame
#'   containing merged front-end data, including patient, fall, medication
#'   analysis, encounter identifiers, and MRP documentation variables.
#' @param retrolektive_mrpbewertung_fe_table A data frame containing
#'   retrospective MRP evaluation front-end data.
#'
#' @return A data frame containing the merged dataset enriched with
#'   retrospective MRP evaluation data, ordered by `record_id`, `meda_dat`,
#'   `mrp_id`, and `ret_id`. Duplicate rows are removed.
#'
#' @details
#' The function performs a two-step merging process:
#'
#' \enumerate{
#'   \item Fully matching retrospective records are identified using an
#'   `inner_join()` on `record_id`, `meda_id` (matched to `ret_meda_id`),
#'   and `mrp_id` (matched to `ret_mrp_zuordnung1`). These matches represent
#'   the most precise linkage between front-end and retrospective data.
#'
#'   \item Remaining retrospective records (not matched in the first step)
#'   are joined using a `left_join()` based on `record_id` and `meda_id`
#'   only.
#' }
#'
#' The two resulting datasets are combined using `rbind()`, duplicates are
#' removed, and unresolved or ambiguous evaluations are retained once with a linkage
#' exclusion reason. The final dataset is sorted for consistent downstream use.
#'
#' Joins are performed with `na_matches = "never"` to prevent matching on
#' missing key values.
#'
#' Note: The `retrolektive_mrpbewertung_fe_table` is expected to contain retrospective
#' MRP evaluation results that are linked to the medication analyses. One medication analysis can
#' result in multiple manually documented but also multiple retrospective algorithmic MRP evaluation,
#' both not nessecarily linked to each other (although they might be linkable via `ret_mrp_zuordnung1`).
#' This may result in duplication of algorithmic MRP
#' evaluation results when merged with the medication analysis data, which is not necessarily wrong
#' but should be kept in mind when interpreting the results.
#'
#' @importFrom dplyr inner_join left_join distinct rename select filter pull arrange
#'
#' @export
addRetrolektiveMRPBewertungData <- function(merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku,
                                            retrolektive_mrpbewertung_fe_table) {
  merged_matching_ret_data <- merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku |>
    dplyr::inner_join(
      retrolektive_mrpbewertung_fe_table |>
        dplyr::filter(!is.na(ret_id)) |>
        dplyr::distinct(),
      by = c(
        "record_id",
        "meda_id" = "ret_meda_id",
        "mrp_id" = "ret_mrp_zuordnung1"
      ),
      na_matches = "never",
      keep = TRUE
    ) |>
    dplyr::rename(record_id = record_id.x) |>
    dplyr::select(-c(record_id.y, ret_meda_id)) |>
    dplyr::distinct()

  matching_ret_ids <- merged_matching_ret_data |>
    dplyr::distinct(record_id, ret_id)
  merged_not_matching_ret_data <- merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku |>
    dplyr::left_join(
      retrolektive_mrpbewertung_fe_table |>
        dplyr::filter(!is.na(ret_id)) |>
        dplyr::anti_join(matching_ret_ids, by = c("record_id", "ret_id")) |>
        dplyr::distinct(),
      by = c("record_id", "meda_id" = "ret_meda_id"),
      na_matches = "never",
      relationship = "many-to-many"
    )

  linked <- dplyr::bind_rows(merged_matching_ret_data, merged_not_matching_ret_data)
  ambiguous_ret <- findAmbiguousWardLinks(linked, "ret_id")
  ambiguous_context <- linked |>
    dplyr::semi_join(ambiguous_ret, by = c("record_id", "ret_id")) |>
    reportingCaseContext("ret_id")
  linked <- linked |>
    dplyr::anti_join(ambiguous_ret, by = c("record_id", "ret_id")) |>
    dplyr::bind_rows(
      linked |>
        dplyr::semi_join(ambiguous_ret, by = c("record_id", "ret_id")) |>
        dplyr::select(dplyr::all_of(names(merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku)))
    )

  unresolved <- retrolektive_mrpbewertung_fe_table |>
    dplyr::filter(!is.na(ret_id)) |>
    dplyr::anti_join(linked, by = c("record_id", "ret_id")) |>
    dplyr::left_join(
      dplyr::mutate(ambiguous_ret, ambiguous = TRUE),
      by = c("record_id", "ret_id")
    ) |>
    dplyr::left_join(ambiguous_context, by = c("record_id", "ret_id"), na_matches = "never") |>
    dplyr::distinct(record_id, ret_id, .keep_all = TRUE) |>
    dplyr::mutate(
      processing_exclusion_reason = addProcessingExclusionReason(
        existing = NA_character_,
        reason = dplyr::if_else(
          dplyr::coalesce(ambiguous, FALSE), "ambiguous_ret_ward_link", "unresolved_ret_meda_id"
        ),
        level = "sub_encounter",
        type = "linkage_issues"
      )
    ) |>
    dplyr::select(-ambiguous)

  merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku_retrolektive <- linked |>
    dplyr::bind_rows(unresolved) |>
    dplyr::distinct() |>
    dplyr::arrange(record_id, meda_dat, mrp_id, ret_id)

  return(merged_fe_pat_fall_meda_table_with_enc_id_mrp_doku_retrolektive)
}

#------------------------------------------------------------------------------#

#' Add Broad Consent Information to Front-End Data
#'
#' Enriches a front-end dataset with information on whether a patient has
#' given valid broad consent for scientific use of their data.
#'
#' @param frontend_tablend A data frame containing front-end data with a
#'   `pat_id` column.
#' @param consent_table A data frame containing consent information,
#'   including patient references, consent status, provision details, and
#'   validity periods.
#'
#' @return A data frame identical to `frontend_tablend` with an additional
#'   logical column `MDAT_wissenschaftlich_nutzen`, indicating whether the
#'   patient has a currently valid consent for his Policy.
#'
#' @details
#' The function extracts patient IDs from the consent table by removing the
#' `"Patient/"` prefix from `cons_patient_ref`. It then filters for active
#' consents that:
#' \itemize{
#'   \item have status `"active"`
#'   \item are of type `"permit"`
#'   \item match a specific consent code system and code
#'   \item are currently valid based on the provision period (`start <= now < end`)
#' }
#'
#' The resulting set of patient IDs is used to create a new logical variable
#' in the front-end dataset, indicating whether each patient has valid broad
#' consent at the current time.
#'
#' @importFrom dplyr mutate filter distinct pull
#'
#' @export
addBroadConsentInformation <- function(frontend_tablend, consent_table) {
  consent_pids <- consent_table |>
    dplyr::mutate(pat_id = sub("^Patient/", "", cons_patient_ref), .keep = "unused") |>
    dplyr::filter(
      cons_status == "active",
      cons_provision_provision_type == "permit",
      cons_provision_provision_code_system == "urn:oid:2.16.840.1.113883.3.1937.777.24.5.3",
      cons_provision_provision_code_code == "2.16.840.1.113883.3.1937.777.24.5.3.8",
      cons_provision_provision_period_start <= as.POSIXct(Sys.time()),
      cons_provision_provision_period_end > as.POSIXct(Sys.time())
    ) |>
    dplyr::distinct(pat_id) |>
    dplyr::pull(pat_id)

  frontend_tablend_with_consent <- frontend_tablend |>
    dplyr::mutate(MDAT_wissenschaftlich_nutzen = pat_id %in% consent_pids)

  return(frontend_tablend_with_consent)
}
