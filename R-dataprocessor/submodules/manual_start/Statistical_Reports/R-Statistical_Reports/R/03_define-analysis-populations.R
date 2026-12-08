#' Filter Data for Full Analysis Set 1
#'
#' Filters front-end summary data to retain only records belonging to the
#' first analysis set according to the earliest encounter period start and
#' the first medication analysis per sub-encounter.
#'
#' The function keeps only records where the encounter period start matches
#' the first encounter period start of the corresponding main encounter.
#' Selects the earliest dated eligible analysis and the earliest dated completed analysis.
#' Only the completed analysis supplies MRP records. Case rows remain available for counting
#' when no analysis qualifies.
#'
#' @param data A data frame containing encounter and medication analysis
#'   information.
#' @param main_enc_id The column identifying main encounters. The column
#'   should be supplied unquoted.
#' @param sub_enc_id The column identifying sub-encounters. The column
#'   should be supplied unquoted.
#' @param enc_period_start The date or date-time column containing the
#'   encounter period start. The column should be supplied unquoted.
#' @param meda_id The medication analysis identifier column used to determine
#'   the first medication analysis. The column should be supplied unquoted.
#' @param first_enc_period_start_col The column containing the first encounter
#'   period start per main encounter. The column should be supplied unquoted.
#'
#' @return A data frame containing records assigned to full analysis set 1,
#'   including the first contact, counted_meda_id for the first eligible analysis,
#'   and MRP records from the first completed analysis where available.
#'
#' @importFrom dplyr distinct
#' @importFrom dplyr filter
#' @importFrom dplyr group_by
#' @importFrom dplyr mutate
#' @importFrom dplyr select
#' @importFrom dplyr ungroup
#' @importFrom stringr str_extract
#'
#' @export
filterFullAnalysisSet1 <- function(
  data = frontend_summary_prep,
  main_enc_id = main_enc_id,
  sub_enc_id = enc_id,
  enc_period_start = enc_period_start,
  meda_id = meda_id,
  first_enc_period_start_col = first_enc_period_start_per_main_enc
) {
  if (!"single_contact_undated" %in% names(data)) data$single_contact_undated <- FALSE
  full_analysis_set_1 <- data |>
    dplyr::filter({{ enc_period_start }} == {{ first_enc_period_start_col }}) |>
    dplyr::group_by({{ main_enc_id }})

  if (any(dplyr::summarise(full_analysis_set_1, n = dplyr::n_distinct({{ sub_enc_id }}, na.rm = TRUE))$n > 1L)) {
    warning("Tied first INTERPOLAR contacts: medication analysis selection omitted for affected cases.")
  }
  # Preserve case rows for other report measures when no unique first contact exists.
  full_analysis_set_1 <- full_analysis_set_1 |>
    dplyr::mutate(
      on_first_contact = dplyr::n_distinct({{ sub_enc_id }}, na.rm = TRUE) == 1L &
        !is.na({{ sub_enc_id }}) &
        dplyr::between(meda_dat, {{ enc_period_start }}, curated_enc_period_end),
      first_meda = firstDatedAnalysis(
        {{ meda_id }}, meda_dat, meda_repeat_instance,
        on_first_contact & medikationsanalyse_complete %in% c("Complete", "Incomplete")
      ),
      first_complete = firstDatedAnalysis(
        {{ meda_id }}, meda_dat, meda_repeat_instance,
        on_first_contact & medikationsanalyse_complete %in% "Complete"
      ),
      # A sole completed analysis on the only historical contact needs no date to establish order.
      first_meda = dplyr::if_else(single_contact_undated %in% TRUE, {{ meda_id }}, first_meda),
      first_complete = dplyr::if_else(single_contact_undated %in% TRUE, {{ meda_id }}, first_complete),
      counted_meda_id = dplyr::if_else({{ meda_id }} == first_meda, {{ meda_id }}, NA),
      selected_complete = dplyr::coalesce({{ meda_id }} == first_complete, FALSE)
    ) |>
    dplyr::filter(!is.na(counted_meda_id) | selected_complete | is.na(first_meda)) |>
    dplyr::mutate(
      {{ meda_id }} := dplyr::if_else(selected_complete | !is.na(counted_meda_id), {{ meda_id }}, NA),
      mrp_id = dplyr::if_else(selected_complete, mrp_id, NA),
      ret_id = dplyr::if_else(selected_complete, ret_id, NA),
      medikationsanalyse_complete = dplyr::if_else(
        selected_complete | !is.na(counted_meda_id), medikationsanalyse_complete, NA_character_
      ),
      retrolektive_mrpbewertung_complete = dplyr::if_else(
        selected_complete, retrolektive_mrpbewertung_complete, NA_character_
      ),
      sub_enc_any_completed_medication_analysis = any(selected_complete),
      sub_enc_any_MRP = any(!is.na(mrp_id) & mrpdokumentation_validierung_complete == "Complete",
        na.rm = TRUE
      ),
      sub_enc_any_algorithmic_MRP = any(!is.na(ret_id) & retrolektive_mrpbewertung_complete != "Unverified",
        na.rm = TRUE
      ),
      eligible_for_algorithmic_MRP_calculation =
        eligible_for_algorithmic_MRP_calculation & sub_enc_any_completed_medication_analysis
    ) |>
    dplyr::ungroup() |>
    dplyr::select(-first_meda, -first_complete, -selected_complete, -on_first_contact) |>
    dplyr::distinct()

  return(full_analysis_set_1)
}

# Multiple joined MRP rows may represent the same medication analysis.
firstDatedAnalysis <- function(id, date, repeat_instance, eligible) {
  candidates <- which(eligible & !is.na(id) & !is.na(date))
  if (!length(candidates)) return(id[NA_integer_])
  earliest <- candidates[date[candidates] == min(date[candidates])]
  if (dplyr::n_distinct(id[earliest]) > 1L) {
    instance <- suppressWarnings(as.integer(repeat_instance[earliest]))
    if (anyNA(instance)) {
      warning("Tied medication analyses lack a REDCap repeat instance; selection omitted.")
      return(id[NA_integer_])
    }
    earliest <- earliest[instance == min(instance)]
    if (dplyr::n_distinct(id[earliest]) > 1L) {
      warning("Tied medication analyses share the earliest repeat instance; selection omitted.")
      return(id[NA_integer_])
    }
  }
  id[earliest[1L]]
}

#------------------------------------------------------------------------------#

# TODO: implement rules for combining short absences for determining length of first interpolar ward contact? -------
# TODO: handle NA end-dates properly (e.g. deceased) -------------
