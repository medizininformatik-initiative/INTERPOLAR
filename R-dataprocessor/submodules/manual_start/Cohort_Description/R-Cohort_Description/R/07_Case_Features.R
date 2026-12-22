#' Match patient events to case windows, irrespective of their Encounter reference
#' @param cases Case rows with hospital_start and the selected end column.
#' @param events Patient events with start_datetime.
#' @param end_column Name of the inclusive window end column.
#' @return Event rows with case_row; one event may belong to concurrent cases.
matchCohortEvents <- function(cases, events, end_column) {
  events <- data.table::copy(data.table::as.data.table(events))
  events[, event_row := .I]
  windows <- cases[, .(
    patient_id,
    window_start = hospital_start,
    window_end = get(end_column), case_row = .I
  )]
  hits <- events[windows,
    on = .(
      patient_id, start_datetime >= window_start,
      start_datetime <= window_end
    ), nomatch = NULL, allow.cartesian = TRUE,
    .(event_row = x.event_row, case_row = i.case_row)
  ]
  result <- events[hits$event_row]
  result[, case_row := hits$case_row]
  result[, event_row := NULL]
  result
}

#' Calculate all code-based case features once for reuse across FAS and periods
#' @param cases One row per case with patient_id, age and code_cutoff.
#' @param diagnoses Normalised ICD events with code and annual icd_terminal status.
#' @param medications Normalised ATC events with code.
#' @param observations Normalised laboratory events with code, relevant, unit_ok,
#'   numeric_ok, abnormal, normal, egfr and value_reference.
#' @param procedures Prepared OPS events with proc_code_code and ops_terminal.
#' @return Case rows with metric columns named for the internal local specification row.
calculateCohortCodeFeatures <- function(cases, diagnoses, medications, observations, procedures) {
  if (!data.table::is.data.table(cases)) cases <- data.table::as.data.table(cases)
  patients <- unique(cases$patient_id)
  batch_size <- 256L
  if (length(patients) <= batch_size) {
    return(calculateCohortCodeFeatureBatch(cases, diagnoses, medications, observations, procedures))
  }

  # Keep all cases of a patient together so overlapping cases share the same
  # event input. Index each source once and materialize only the needed columns.
  case_batches <- split(seq_len(nrow(cases)), (match(cases$patient_id, patients) - 1L) %/% batch_size)
  event_columns <- list(
    diagnoses = c("code", "icd_terminal"),
    medications = "code",
    observations = c(
      "code", "relevant", "unit_ok", "numeric_ok", "abnormal", "normal", "egfr",
      "value_reference"
    ),
    procedures = c("proc_code_code", "ops_terminal")
  )
  sources <- list(diagnoses, medications, observations, procedures)
  sources <- lapply(sources, function(events) {
    if (!data.table::is.data.table(events)) events <- data.table::as.data.table(events)
    data.table::setindexv(events, "patient_id")
    events
  })
  results <- lapply(case_batches, function(rows) {
    batch <- cases[rows]
    ids <- unique(batch$patient_id)
    events <- Map(function(event_table, columns) {
      keep <- intersect(c("patient_id", "start_datetime", columns), names(event_table))
      event_table[.(ids), on = "patient_id", nomatch = NULL, ..keep]
    }, sources, event_columns)
    calculateCohortCodeFeatureBatch(batch, events[[1]], events[[2]], events[[3]], events[[4]])
  })
  data.table::rbindlist(results)[order(unlist(case_batches, use.names = FALSE))]
}

calculateCohortCodeFeatureBatch <- function(cases, diagnoses, medications, observations, procedures) {
  cases <- data.table::copy(data.table::as.data.table(cases))
  # A missing cutoff cannot establish a zero, even when no events matched.
  validPeriod <- function(end_column) {
    end <- cases[[end_column]]
    is.finite(cases$hospital_start) & is.finite(end) & cases$hospital_start <= end
  }
  cutoff_valid <- validPeriod("code_cutoff")
  zeroIfAbsent <- function(x) data.table::fifelse(is.na(x), 0, x)
  cutoffCount <- function(x) data.table::fifelse(cutoff_valid, zeroIfAbsent(x), NA_real_)
  put <- function(row, value) data.table::set(cases, j = paste0("m", row), value = value)
  count <- function(events, selected, available = rep(TRUE, nrow(events))) {
    result <- rep(NA_real_, nrow(cases))
    result[unique(events$case_row[which(available)])] <- 0
    chosen <- events[which(selected)]
    if (nrow(chosen)) {
      totals <- chosen[, .(value = data.table::uniqueN(code)), by = case_row]
      result[totals$case_row] <- totals$value
    }
    result
  }
  # Coverage counts use all cases with an ordered, finite observation window.
  coverage <- function(events, selected, end_column) {
    valid <- validPeriod(end_column)
    result <- rep(NA, nrow(cases))
    result[valid] <- seq_len(nrow(cases))[valid] %in% events$case_row[which(selected)]
    result
  }
  # Check before syntax filtering: a malformed code is recorded but cannot establish terminal status.
  codeRecorded <- function(events, end_column) {
    coverage(events, !is.na(events$code) & nzchar(trimws(events$code)), end_column)
  }
  icd <- matchCohortEvents(cases, diagnoses, "hospital_end")
  icd_recorded <- codeRecorded(icd, "hospital_end")
  icd <- icd[!is.na(code) & grepl("^[A-Z][0-9]{2}([.][0-9A-Z]{1,2})?[!+*]?$", code)]
  full <- count(icd, icd$icd_terminal %in% TRUE, !is.na(icd$icd_terminal))
  put(65, data.table::fifelse(icd_recorded, full > 0, FALSE))
  put(67, zeroIfAbsent(full))
  truncated <- data.table::copy(icd)
  truncated[, code := substr(code, 1, 3)]
  icd_hit <- coverage(icd, rep(TRUE, nrow(icd)), "hospital_end")
  put(69, icd_hit)
  categories <- count(truncated, rep(TRUE, nrow(truncated)))
  put(71, zeroIfAbsent(categories))
  # The shared diagnosis loader already excludes refuted and erroneous diagnoses.
  cci <- rep(NA_real_, nrow(cases))
  if (nrow(icd)) {
    etlutils::addCharlsonScore(icd, "case_row", "code", cciColumnName = "cci")
    scores <- unique(icd[, .(case_row, cci)])
    cci[scores$case_row] <- scores$cci
  }
  put(76, cci)
  put(74, cci + pmin(4, pmax(0, floor(cases$age / 10) - 4)))
  atc <- matchCohortEvents(cases, medications, "code_cutoff")
  atc <- atc[!is.na(code) & grepl("^[ABCDGHJLMNPRSV]([0-9]{2}([A-Z]([A-Z]([0-9]{2})?)?)?)?$", code)]
  atc[, full := nchar(code) == 7L]
  put(80, coverage(atc, rep(TRUE, nrow(atc)), "code_cutoff"))
  put(82, count(atc, atc$full) > 0)
  full_atc <- atc[full == TRUE]
  put(85, cutoffCount(count(full_atc, rep(TRUE, nrow(full_atc)))))
  full_atc[, code := substr(code, 1, 4)]
  put(87, cutoffCount(count(full_atc, rep(TRUE, nrow(full_atc)))))
  for (i in seq_along(strsplit("ABCDGHJLMNPRSV", "")[[1]])) {
    letter <- strsplit("ABCDGHJLMNPRSV", "")[[1]][i]
    selected <- startsWith(atc$code, letter)
    put(91 + (i - 1) * 5, coverage(atc, selected, "code_cutoff"))
    put(93 + (i - 1) * 5, count(atc, selected & atc$full) > 0)
  }
  # Apply the same unit, value and reference checks within each LOINC scope.
  putLoinc <- function(obs, base, window) {
    offset <- if (window == "hospital_end") 12L else 0L
    criteria <- list(
      rep(TRUE, nrow(obs)), obs$unit_ok, obs$numeric_ok,
      obs$numeric_ok & obs$abnormal, obs$numeric_ok & obs$normal
    )
    rows <- c(0, 2, 4, 7, 9)
    for (i in seq_along(criteria)) {
      # Normality requires at least one assessable numeric reference range.
      available <- if (i > 3) obs$numeric_ok & (!is.na(obs$abnormal) | !is.na(obs$normal)) else rep(TRUE, nrow(obs))
      n <- count(obs, criteria[[i]], available)
      if (i == 1L) {
        hit <- coverage(obs, criteria[[i]], window)
        n[which(!hit)] <- 0
        n[is.na(hit)] <- NA_real_
      }
      put(base + offset + rows[i], n > 0)
      put(base + 24 + offset + rows[i], if (window == "code_cutoff") cutoffCount(n) else zeroIfAbsent(n))
    }
  }
  for (window in c("code_cutoff", "hospital_end")) {
    obs <- matchCohortEvents(cases, observations, window)
    # Only a shared discharge/admission timestamp belongs to the next stay.
    # The MedA/three-day cutoff and isolated discharge remain inclusive.
    if ("lab_handover" %in% names(cases)) {
      obs <- obs[!(cases$lab_handover[case_row] & start_datetime == cases$hospital_end[case_row])]
    }
    obs <- obs[!is.na(code) & grepl("^[0-9]+-[0-9]$", code)]
    wp7 <- obs[relevant == TRUE]
    putLoinc(obs, 162L, window)
    putLoinc(wp7, 210L, window)
    renal <- wp7[egfr == TRUE]
    valid <- renal$numeric_ok
    # Both eGFR blocks use all cases with a known window for presence.
    present <- coverage(renal, valid, window)
    base <- if (window == "hospital_end") 264L else 257L
    put(base, present)
    put(base + 3, count(renal, valid & renal$abnormal, valid & !is.na(renal$abnormal)) > 0)
    put(base + 5, count(renal, valid & renal$normal, valid & !is.na(renal$normal)) > 0)
    base <- if (window == "hospital_end") 280L else 271L
    put(base, present)
    valid <- valid & is.finite(renal$value_reference)
    for (i in 1:3) {
      selected <- list(
        renal$value_reference < 90,
        renal$value_reference >= 90 & renal$value_reference <= 130,
        renal$value_reference > 130
      )[[i]]
      put(base + c(3, 5, 7)[i], count(renal, valid & selected, valid) > 0)
    }
  }
  ops <- matchCohortEvents(cases, procedures, "code_cutoff")
  ops[, code := proc_code_code]
  ops_recorded <- codeRecorded(ops, "code_cutoff")
  ops <- ops[!is.na(code) & grepl("^[135689]-[0-9a-z]{3}([.][0-9a-z]+)?$", code)]
  # All chapters share the same denominator. Only the positive matches depend on the chapter.
  terminalOps <- function(selected) {
    hits <- count(ops, selected & ops$ops_terminal, !is.na(ops$ops_terminal))
    data.table::fifelse(ops_recorded, hits > 0, FALSE)
  }
  put(291, coverage(ops, rep(TRUE, nrow(ops)), "code_cutoff"))
  put(293, terminalOps(TRUE))
  for (i in seq_along(c("1", "3", "5", "8", "9"))) {
    selected <- startsWith(ops$code, c("1", "3", "5", "8", "9")[i])
    put(297 + (i - 1) * 5, coverage(ops, selected, "code_cutoff"))
    put(299 + (i - 1) * 5, terminalOps(selected))
  }
  for (row in c(322, 324)) {
    prefixes <- if (row == 322) c("8-853", "8-854", "8-855", "8-857", "8-85a")
    else c("8-015.y", "8-017", "8-125", "5-450.3", "5-431.2")
    selected <- Reduce(`|`, lapply(prefixes, function(prefix) startsWith(ops$code, prefix)))
    put(row, coverage(ops, selected, "code_cutoff"))
  }
  cases
}
