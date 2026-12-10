#' Load stored MRP counts and completed REDCap reviews
#' @param record_ids REDCap record IDs with patient_id.
#' @return Counts by case and MedA, and completed reviews by patient and MedA.
loadCohortAlgorithmicReviews <- function(record_ids) {
  calculations <- etlutils::dbGetReadOnlyQuery(
    paste0(
      "SELECT DISTINCT enc_id AS case_id, meda_id, ret_id, dp_mrp_calculations_id ",
      "FROM v_dp_mrp_calculations WHERE meda_id IS NOT NULL"
    ),
    lock_id = "Cohort Description: algorithmic MRPs"
  )
  reviews <- etlutils::dbGetReadOnlyQuery(
    paste0(
      "SELECT DISTINCT record_id, ret_meda_id AS meda_id, ret_id, ",
      "ret_gewissheit1, ret_gewiss_grund1_abl, ret_gewiss_grund1_abl_01 ",
      "FROM v_retrolektive_mrpbewertung_fe_last_version ",
      "WHERE retrolektive_mrpbewertung_complete = 'Complete'"
    ),
    lock_id = "Cohort Description: completed MRP reviews"
  )
  list(calculations = calculations, reviews = merge(reviews, record_ids, by = "record_id", sort = FALSE))
}

# Preserve a result exactly when every possible first MedA gives that result.
agreedCohortValue <- function(values) {
  if (all(values == values[1L])) values[1L] else values[NA_integer_]
}

#' Add FAS 4 flags and counts for the first completed MedA of the hospital case
#' @param cases Case features.
#' @param first First completed MedA of the case, with its location.
#' @param first_ip First completed MedA during the first IP stay.
#' @param evidence Stored calculations and completed reviews, or NULL.
#' @return Case features with FAS evidence and MRP counts.
addCohortAlgorithmicMRPFlags <- function(cases, first, first_ip, evidence) {
  cases[, `:=`(
    has_reviewed_algorithmic_mrp = FALSE,
    has_irrelevant_algorithmic_mrp = FALSE,
    has_relevant_algorithmic_mrp = FALSE,
    first_meda_location = NA_character_, first_meda_mrps = 0L, first_meda_has_mrp = FALSE
  )]
  cases[first$case_row, first_meda_location := first$meda_location]
  if (is.null(evidence) || !nrow(evidence$calculations)) return(cases)

  calculations <- evidence$calculations
  meda_key <- c("case_id", "meda_id")
  counts <- merge(first[, c(meda_key, "case_row"), with = FALSE], calculations, by = meda_key)
  counts <- counts[, .(n = data.table::uniqueN(ret_id[!is.na(ret_id) & nzchar(ret_id)]) +
    data.table::uniqueN(dp_mrp_calculations_id[is.na(ret_id) | !nzchar(ret_id)], na.rm = TRUE)),
  by = .(case_row, meda_id)
  ]
  candidates <- first[, .(case_row, meda_id, n = 0L)]
  candidates[counts, on = .(case_row, meda_id), n := i.n]
  totals <- candidates[, .(n = agreedCohortValue(n), has_mrp = agreedCohortValue(n > 0L)), by = case_row]
  cases[totals$case_row, `:=`(first_meda_mrps = totals$n, first_meda_has_mrp = totals$has_mrp)]

  eligible <- merge(first_ip[, .(patient_id, case_id, meda_id, case_row)], calculations, by = meda_key)
  review_key <- c("patient_id", "meda_id")
  reviewed <- merge(unique(eligible[, .(patient_id, meda_id, case_row)]),
    unique(evidence$reviews[, ..review_key]),
    by = review_key
  )
  # FAS 4 requires both kinds of evidence on the same MedA. Only the subgroups
  # require the completed review to identify the same calculated MRP.
  candidates <- first_ip[, .(case_row, meda_id, reviewed = FALSE, irrelevant = FALSE, relevant = FALSE)]
  candidates[reviewed, on = .(case_row, meda_id), reviewed := TRUE]
  matched <- merge(
    unique(eligible[!is.na(ret_id) & nzchar(ret_id), .(patient_id, meda_id, case_row, ret_id)]),
    evidence$reviews,
    by = c(review_key, "ret_id"), allow.cartesian = TRUE
  )
  irrelevant <- "MRP sachlich richtig, aber klinisch nicht relevant"
  matched[, `:=`(
    is_irrelevant = ret_gewissheit1 %in% "MRP nicht bestätigt" &
      (ret_gewiss_grund1_abl %in% irrelevant | ret_gewiss_grund1_abl_01 %in% irrelevant),
    is_relevant = ret_gewissheit1 %in% c(
      "MRP bestätigt", "MRP bestätigt und von Stationsapotheker vorher identifiziert"
    )
  )]
  # Contradictory reviews of one MRP provide neither subgroup classification.
  flags <- matched[, .(irrelevant = any(is_irrelevant), relevant = any(is_relevant)),
    by = .(case_row, meda_id, ret_id)
  ]
  candidates[flags[irrelevant & !relevant], on = .(case_row, meda_id), irrelevant := TRUE]
  candidates[flags[relevant & !irrelevant], on = .(case_row, meda_id), relevant := TRUE]
  outcomes <- candidates[, .(
    reviewed = agreedCohortValue(reviewed), irrelevant = agreedCohortValue(irrelevant),
    relevant = agreedCohortValue(relevant)
  ), by = case_row]
  cases[outcomes$case_row, `:=`(
    has_reviewed_algorithmic_mrp = outcomes$reviewed, has_irrelevant_algorithmic_mrp = outcomes$irrelevant,
    has_relevant_algorithmic_mrp = outcomes$relevant
  )]
  cases
}
