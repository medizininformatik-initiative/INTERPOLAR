# Rows are distinct hospital cases sorted by start within each patient. A
# running maximum also finds long stays containing several shorter stays.
# For non-IP rows, only intersections with an IP case count.
markCohortOverlaps <- function(start, end, ip) {
  start <- as.numeric(start)
  end <- as.numeric(end)
  before <- data.table::shift(cummax(end), fill = -Inf) > start
  after <- data.table::shift(start, type = "lead", fill = Inf) < end
  if (all(ip)) return(before | after)
  ip_before <- data.table::shift(cummax(ifelse(ip, end, -Inf)), fill = -Inf) > start
  ip_after <- data.table::shift(rev(cummin(rev(ifelse(ip, start, Inf)))), type = "lead", fill = Inf) < end
  ifelse(ip, before | after, ip_before | ip_after)
}

# History contains all eligible IMP and SS facility encounters of the patients
# under review, including stays outside INTERPOLAR. Repeated codings are one case.
screenCohortOverlaps <- function(cases, history, periods, timezone, directory) {
  keys <- c("patient_id", "case_id")
  stays <- unique(history[, .(patient_id, case_id = enc_id, hospital_start = enc_period_start, hospital_end = enc_period_end)])
  stays <- stays[!is.na(case_id) & nzchar(case_id)]
  stays[, uncertain := !is.finite(hospital_start) | !is.finite(hospital_end) | hospital_end <= hospital_start |
    duplicated(stays, by = keys) | duplicated(stays, by = keys, fromLast = TRUE)]
  valid <- stays[uncertain == FALSE]
  valid[, `:=`(ip_case = FALSE, direct = FALSE, handover = FALSE)]
  valid[cases, on = keys, ip_case := TRUE]
  data.table::setorder(valid, patient_id, hospital_start, hospital_end)
  # Avoid materializing all pairs of concurrent admissions.
  repeated <- duplicated(valid$patient_id) | duplicated(valid$patient_id, fromLast = TRUE)
  valid[repeated, direct := markCohortOverlaps(hospital_start, hospital_end, ip_case), by = patient_id]
  valid[unique(valid[, .(patient_id, hospital_start)]),
    on = .(patient_id, hospital_end = hospital_start), handover := TRUE
  ]
  affected <- valid[direct == TRUE]
  excluded <- unique(affected$patient_id)
  lost <- cases[patient_id %in% excluded]
  # TRS and RES may both include the same case. Count it once per source.
  eligible <- unique(cohortFas1Cases(lost, periods, timezone)[, ..keys])
  # The flowchart uses the same denominator throughout. A non-IP counterpart
  # explains an exclusion locally but is not a lost cohort case.
  audit <- cases[, .(patient_id, case_id, hospital_start, hospital_end)]
  audit[, `:=`(
    ip_case = TRUE, direct = FALSE, excluded_patient = patient_id %in% excluded, otherwise_fas1 = FALSE,
    uncertain = !is.finite(hospital_start) | !is.finite(hospital_end) | hospital_end <= hospital_start
  )]
  audit[stays[uncertain == TRUE], on = keys, uncertain := TRUE]
  audit[affected, on = keys, direct := TRUE]
  audit[eligible, on = keys, otherwise_fas1 := TRUE]
  additional <- audit[excluded_patient & !direct]
  quality <- data.table::data.table(
    check = c(
      "patients_before_overlap_check", "cases_before_overlap_check",
      "overlap_excluded_patients", "overlap_direct_cases", "overlap_additional_cases",
      "overlap_unassessable_cases", "overlap_excluded_fas1_cases", "overlap_additional_fas1_cases"
    ),
    count = c(
      data.table::uniqueN(cases$patient_id), nrow(cases), length(excluded), sum(audit$direct),
      nrow(additional), sum(audit$uncertain), nrow(eligible), sum(additional$otherwise_fas1)
    )
  )
  if (!is.null(directory)) {
    external <- affected[ip_case == FALSE]
    external[, `:=`(excluded_patient = TRUE, otherwise_fas1 = FALSE, handover = NULL)]
    details <- data.table::rbindlist(list(audit[excluded_patient | uncertain], external), use.names = TRUE)
    data.table::setorder(details, patient_id, hospital_start, case_id)
    details[, reason := data.table::fcase(
      direct, "overlap",
      excluded_patient, "other_case_of_excluded_patient",
      default = "undetermined_interval"
    )]
    data.table::fwrite(details[, .(
      patient_id, case_id, hospital_start, hospital_end, ip_case,
      uncertain, excluded_patient, reason, otherwise_fas1
    )], file.path(directory, "overlapping_hospital_cases.csv"), na = "NA")
  }
  retained <- cases[!patient_id %in% excluded]
  retained[, lab_handover := FALSE]
  retained[valid[handover == TRUE & ip_case == TRUE], on = keys, lab_handover := TRUE]
  list(cases = retained, quality = quality)
}
