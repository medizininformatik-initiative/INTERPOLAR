# Exact R4 code sets used by the descriptive reference implementation.
dqaR4Codes <- list(
  pat_gender = "male female other unknown",
  enc_status = "planned arrived triaged in-progress onleave finished cancelled entered-in-error unknown",
  obs_status = "registered preliminary final amended corrected cancelled entered-in-error unknown",
  medreq_status = "active on-hold cancelled completed entered-in-error stopped draft unknown",
  medreq_intent = "proposal plan directive order original-order reflex-order filler-order instance-order option",
  cons_status = "draft proposed active rejected inactive entered-in-error"
)

dqaFrequencyChecks <- function(item, frequencies) {
  findings <- character()
  if (isTRUE(item$distribution_status == "Parserfehler")) findings <- c(findings, "Häufigkeiten nicht lesbar")
  if (isTRUE(item$duplicate_value_groups > 0)) findings <- c(findings, "Doppelte Ausprägung")
  counts <- c(item$empty, item$distinct_values)
  if (any(counts < 0 | counts != floor(counts), na.rm = TRUE)) findings <- c(findings, "Ungültige Anzahl")
  if (isTRUE(item$distinct_values == 0) && (nrow(frequencies) || !is.na(item$min) || !is.na(item$max))) {
    findings <- c(findings, "Werte trotz null Ausprägungen")
  }
  if (
    nrow(frequencies) && !any(frequencies$information_class == "Unterdrückte Kleingruppe") &&
    isTRUE(item$distinct_values != nrow(frequencies))
  ) {
    findings <- c(findings, "Anzahl der Ausprägungen weicht von DISTINCT_VALUES ab")
  }
  findings
}


dqaNumber <- function(x) {
  result <- suppressWarnings(as.numeric(x))
  result[!is.finite(result)] <- NA_real_
  result
}

dqaTime <- function(x) {
  if (is.na(x) || !nzchar(x)) return(NA_real_)
  if (grepl("^[0-9]{2}:[0-9]{2}", x)) x <- paste("1970-01-01", x)
  x <- sub("Z$", "+0000", sub("T", " ", x, fixed = TRUE))
  x <- sub("([+-][0-9]{2}):([0-9]{2})$", "\\1\\2", x)
  fmt <- if (nchar(x) == 10L) "%Y-%m-%d" else if (nchar(x) == 16L) "%Y-%m-%d %H:%M" else "%Y-%m-%d %H:%M:%OS"
  if (grepl("[+-][0-9]{4}$", x)) fmt <- paste0(fmt, "%z")
  as.numeric(as.POSIXct(x, format = fmt, tz = "UTC"))
}

reviewDqaElement <- function(item, frequencies, ranges) {
  check <- function(ok, warning = "Widerspruch") {
    if (is.na(ok)) "nicht prüfbar" else if (ok) "unauffällig" else warning
  }
  fields <- c("min", "q1", "median", "q3", "max", "avg", "se", "sd")
  raw <- unlist(item[, ..fields], use.names = FALSE)
  temporal <- item$value_type %in% c("date", "datetime")
  numbers <- dqaNumber(raw)
  if (temporal) numbers[1:6] <- vapply(raw[1:6], dqaTime, numeric(1))
  arithmetic <- (temporal || item$value_type == "numeric") && any(!is.na(raw) & nzchar(raw))
  invalid <- fields[!is.na(raw) & nzchar(raw) & is.na(numbers)]
  ordered <- numbers[1:5]
  ordered <- ordered[!is.na(ordered)]
  sorted <- if (arithmetic && length(ordered) >= 2L) all(diff(ordered) >= 0) else NA
  low <- numbers[1]
  high <- numbers[5]
  q1 <- numbers[2]
  q3 <- numbers[4]
  center <- numbers[3]
  average <- numbers[6]
  spread <- numbers[7:8]
  continuous <- item$value_type == "numeric" && item$domain == "FHIR" &&
    !grepl("_code$|_status$|postal|postcode", item$element, ignore.case = TRUE)
  valid <- continuous && isTRUE(sorted) && isTRUE(q3 > q1)
  lower <- upper <- skew <- NA_real_
  if (valid) {
    lower <- q1 - 1.5 * (q3 - q1)
    upper <- q3 + 1.5 * (q3 - q1)
    skew <- (q3 + q1 - 2 * center) / (q3 - q1)
  }
  visible <- frequencies[information_class != "Unterdrückte Kleingruppe" & is.finite(count)]
  numeric_values <- dqaNumber(visible$value)
  weights <- visible$count
  denominator <- sum(weights[is.finite(numeric_values)])
  outside <- function(a, b) {
    if (!denominator || is.na(a) || is.na(b)) return(NA_real_)
    sum(weights[numeric_values < a | numeric_values > b], na.rm = TRUE)
  }
  tails <- outside(lower, upper)
  limits <- if (item$value_type == "numeric") ranges[[item$element]]
  if (item$value_type == "numeric" && grepl("^(medadm_dosage_dose|med(req_doseinstruc|stat_dosage)_doseandrate_dosequantity)_value$", item$element)) {
    limits <- list(0, Inf, "Negative Dosiswerte auf Vorzeichen und Mapping prüfen.")
  }
  beyond <- assessed <- NA_real_
  reference_ok <- NA
  if (length(limits)) {
    beyond <- outside(limits[[1]], limits[[2]])
    if (is.finite(beyond)) assessed <- denominator
    if (is.finite(beyond) || all(is.finite(c(low, high)))) {
      reference_ok <- !any(c(beyond > 0, low < limits[[1]], high > limits[[2]]), na.rm = TRUE)
    }
  }
  note <- if (length(limits)) limits[[3L]] else "Kein fachlich bestätigter Wertebereich."
  codes <- if (item$domain == "FHIR") dqaR4Codes[[item$element]]
  boolean <- isTRUE(tolower(item$data_type) == "boolean")
  if (length(codes) || boolean) {
    allowed <- if (length(codes)) strsplit(codes, " ", fixed = TRUE)[[1L]] else c("true", "false", "t", "f", "0", "1")
    labels <- if (length(codes)) visible$value else tolower(visible$value)
    if (sum(weights) > 0) {
      assessed <- sum(weights)
      beyond <- sum(weights[!labels %in% allowed])
      reference_ok <- beyond == 0
    }
    note <- paste("Zulässige Codes", paste(allowed, collapse = ", "), "· nur sichtbare Werte")
  } else if (temporal && is.finite(high) && grepl("^[0-9]{4}-", item$max)) {
    day <- substr(item$max, 1, 10)
    export <- substr(item$snapshot, 1, 10)
    if (day >= "2100-01-01") {
      reference_ok <- FALSE
      note <- "Mögliches technisches Enddatum ab dem Jahr 2100."
    } else if (length(export) && nzchar(export)) {
      reference_ok <- day <= export
      note <- if (reference_ok) "Maximum bis zum Exportdatum." else "Maximum nach dem Exportdatum. Planung oder Datumsverschiebung prüfen."
    }
  }
  problems <- dqaFrequencyChecks(item, frequencies)
  if (isTRUE(item$distinct_values == 0)) reference_ok <- NA

  countClass <- function(label) sum(frequencies$count[frequencies$information_class == label])
  unknown <- countClass("Unbekannt-Angabe")
  placeholder <- countClass("Platzhalter / leerer Text")
  total <- item$reported_value_count_sum
  missing_share <- dominant <- NA_real_
  if (isTRUE(total > 0)) {
    missing_share <- (unknown + placeholder) / total
    if (nrow(visible)) dominant <- max(weights) / total
  }
  shape <- if (isTRUE(abs(skew) > .8)) "stark asymmetrische mittlere Verteilung" else if (is.finite(skew)) "Quartile mit Streuung" else if (continuous && isTRUE(q1 == q3)) "konstant / IQR = 0" else "nicht bestimmbar"
  tests <- c(
    numeric_format = check(if (length(problems)) FALSE else if (arithmetic) !length(invalid) else NA),
    order = check(sorted),
    mean = check(if (isTRUE(sorted) && !temporal && all(is.finite(c(low, high, average)))) low <= average && average <= high else NA),
    spread = check(if (arithmetic && any(is.finite(spread))) all(spread >= 0, na.rm = TRUE) else NA),
    reference = check(reference_ok, "Prüfhinweis"),
    distribution = check(if (valid) !any(c(tails > 0, low < lower, high > upper, abs(skew) > .8), na.rm = TRUE) else NA, "Prüfhinweis"),
    information_check = check(missing_share == 0, "Prüfhinweis")
  )
  cbind(item, data.table::as.data.table(as.list(tests)), data.table::data.table(
    iqr = if (valid && all(is.finite(c(low, high)))) {
      if (low < lower || high > upper) "Randwerte außerhalb" else "Min/Max innerhalb"
    } else "nicht prüfbar",
    code_check = "Keine vollständige Terminologieprüfung",
    assessment_note = "Keine vollständige klinische Validitätsbestätigung",
    clinical_check = "Keine klinische Bereichsprüfung ohne verknüpfte Analyte / Einheiten / Wirkstoffe",
    export_type = "Value", invalid_statistics = paste(c(invalid, problems), collapse = ", "),
    formal_findings = sum(tests == "Widerspruch"), plausibility_findings = sum(tests == "Prüfhinweis"),
    status = if (any(tests == "Widerspruch")) "Widerspruch" else if (any(tests == "Prüfhinweis")) "Prüfhinweis" else if (all(tests == "nicht prüfbar")) "nicht prüfbar" else "Kein Befund in prüfbaren Regeln",
    iqr_low = lower, iqr_high = upper, iqr_tail_count = tails, iqr_tail_share = tails / denominator,
    bowley_skewness = skew, distribution_shape = shape,
    visible_outside_count = beyond, visible_checked_count = assessed, visible_outside_share = beyond / assessed,
    reference_note = note,
    distribution_note = if (is.finite(tails)) sprintf("%g / %g sichtbare Zahlenwerte außerhalb [%g, %g].", tails, denominator, lower, upper) else "Keine prüfbare IQR-Verteilung.",
    dominant_share = dominant, noninformative_share = missing_share, value_groups = nrow(frequencies),
    placeholder_count = placeholder, unknown_count = unknown, suppressed_count = countClass("Unterdrückte Kleingruppe"),
    absence_reason_count = countClass("Dokumentierter Fehlgrund"),
    information_note = if (length(problems)) paste(problems, collapse = ". ") else if (is.finite(total)) {
      sprintf("%g / %g Wert-Counts sind Platzhalter oder unbekannt. Unterdrückte Werte bleiben getrennt.", placeholder + unknown, total)
    } else "Nenner unbekannt oder maskiert.",
    information = if (isTRUE(item$distinct_values == 1)) "Konstant" else if (isTRUE(item$distinct_values > 1)) "Variabel" else "nicht prüfbar",
    categorical_dominance = if (isTRUE(dominant >= .95)) "Dominante Kategorie" else "kein Dominanzhinweis in den sichtbaren Kategorien"
  ))
}

dqaHistogram <- function(item, values) {
  if (item$value_type != "numeric") return(NULL)
  x <- dqaNumber(values$value)
  keep <- is.finite(x) & is.finite(values$count)
  x <- x[keep]
  if (!length(x)) return(NULL)
  breaks <- seq(min(x), max(x), length.out = 21L)
  if (anyDuplicated(breaks)) breaks <- c(min(x), max(x))
  bins <- findInterval(x, breaks, all.inside = TRUE)
  data.table::data.table(
    bin_low = utils::head(breaks, -1), bin_high = utils::tail(breaks, -1),
    count = vapply(seq_len(length(breaks) - 1L), function(i) sum(values$count[keep][bins == i]), numeric(1)),
    member = item$member, source_file = item$source_file, kind = "Gewichtete veröffentlichte Wert-Counts; letztes Intervall rechts geschlossen"
  )
}

poolDqaValues <- function(elements, values) {
  if (!nrow(values)) return(list())
  keys <- c("domain", "resource", "element")
  totals <- elements[values_publishable == TRUE & reported_value_count_sum > 0, .(
    reported_denominator = sum(reported_value_count_sum), contributing_sites = data.table::uniqueN(site), value_type = value_type[1]
  ), by = keys]
  rows <- values[is.finite(share_reported_values) & information_class != "Unterdrückte Kleingruppe", .(
    published_count = sum(count), explicit_sites = data.table::uniqueN(site), sites = paste(unique(site), collapse = ", "),
    site_share_min = min(share_reported_values), site_share_max = max(share_reported_values),
    site_share_median = stats::median(share_reported_values),
    site_share_q1 = stats::quantile(share_reported_values, .25, names = FALSE),
    site_share_q3 = stats::quantile(share_reported_values, .75, names = FALSE)
  ), by = c(keys, "value")]
  if (!nrow(rows)) return(list())
  result <- merge(rows, totals, by = keys)
  result[, share_lower := published_count / reported_denominator]
  result[, numeric_pool_allowed := domain == "FHIR" & element == "enc_age_at_admission"]
  result[, note := "Nur veröffentlichte Wert-Counts. Nicht einzeln gemeldete Werte bleiben unbekannt."]
  result
}
