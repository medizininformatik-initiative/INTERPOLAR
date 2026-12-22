poolCohortMoments <- function(size, average, deviation) {
  total <- sum(size)
  active <- size > 0
  result <- list(mean = NA_real_, sd = NA_real_)
  if (!is.finite(total) || total == 0 || !all(is.finite(average[active]))) return(result)
  result$mean <- stats::weighted.mean(average[active], size[active])
  repeated <- size > 1
  if (total < 2 || !all(is.finite(deviation[repeated]) & deviation[repeated] >= 0)) return(result)
  within <- sum((size[repeated] - 1) * deviation[repeated]^2)
  between <- sum(size[active] * (average[active] - result$mean)^2)
  result$sd <- sqrt((within + between) / (total - 1))
  result
}

cohortNumber <- function(x) {
  result <- suppressWarnings(as.numeric(x))
  result[!is.finite(result)] <- NA_real_
  result
}

cohortCount <- function(x) {
  result <- cohortNumber(x)
  result[result < 0 | result != floor(result)] <- NA_real_
  result
}

# Undo writeCohortCsv's timestamp formatting on the same UTC day scale
# used by calculateCohortCells. Standard deviations are already in days.
cohortDateMetrics <- c(9L, 10L, 12L, 13L)

cohortStatisticValue <- function(values, dates) {
  result <- cohortNumber(values)
  if (any(dates)) {
    time <- as.POSIXct(values[dates], format = "%Y-%m-%d %H:%M:%S", tz = etlutils::GLOBAL_TIMEZONE)
    result[dates] <- as.numeric(time) / 86400 + 25569
  }
  result
}

formatCohortTime <- function(days) {
  time <- as.POSIXct(round((days - 25569) * 86400), origin = "1970-01-01", tz = "UTC")
  format(time, "%Y-%m-%d %H:%M:%S", tz = etlutils::GLOBAL_TIMEZONE)
}

# One approved row per site. Keep missing inputs unknown for each statistic
# independently, including when a different statistic can still be computed.
combineCohortRow <- function(contributions, expected, label = contributions$Characteristic[1L], metric = contributions$metric[1L]) {
  stopifnot(!anyDuplicated(contributions$site))
  sizes <- cohortCount(contributions$N)
  counts <- cohortCount(contributions$n)
  missing <- cohortCount(contributions[["Missing Information"]])
  total <- sum(sizes)
  events <- sum(counts)
  dated <- isTRUE(metric %in% cohortDateMetrics)
  averages <- cohortStatisticValue(contributions$Mean, dated)
  unavailable <- "nicht berechnet"
  if (dated) {
    # Berlin's spring gap can be normalised by the OS. In autumn either of
    # two instants an hour apart can produce the same offset-free timestamp.
    stamps <- contributions$Mean
    invalid <- !is.finite(averages) | formatCohortTime(averages) != stamps |
      formatCohortTime(averages - 1 / 24) == stamps | formatCohortTime(averages + 1 / 24) == stamps
    if (any(invalid & sizes > 0, na.rm = TRUE)) unavailable <- "Zeitpunkt fehlt, ist ungültig oder mehrdeutig"
    averages[invalid] <- NA_real_
  }
  moments <- poolCohortMoments(sizes, averages, cohortNumber(contributions$SD))
  ratio <- if (isTRUE(total > 0 && all(counts <= sizes)) && all(nzchar(contributions[["Proportion (estimate)"]]))) events / total else NA_real_
  # Local person counts cannot establish a unique cross-site patient count.
  if (isTRUE(label == "Number of patients")) {
    total <- events <- ratio <- NA_real_
    moments <- list(mean = NA_real_, sd = NA_real_)
  }
  data.table::data.table(
    K_expected = expected, K = nrow(contributions), sites = paste(contributions$site, collapse = ", "),
    windows = paste(unique(contributions$period), collapse = " | "),
    versions = paste(unique(contributions$analysis_version), collapse = " | "),
    N = total, n = events, missing = sum(missing), proportion = ratio,
    mean = moments$mean, mean_timestamp = if (dated) formatCohortTime(moments$mean) else NA_character_, sd = moments$sd,
    proportion_status = if (!any(nzchar(contributions[["Proportion (estimate)"]]))) "nicht anwendbar" else if (is.finite(ratio)) "auswertbar" else "Zähler oder Nenner fehlt, ist maskiert oder ungültig",
    mean_status = if (is.finite(moments$mean)) "auswertbar" else unavailable,
    sd_status = if (!is.finite(moments$sd)) unavailable else if (dated) "auswertbar (Tage)" else "auswertbar",
    count_status = if (isTRUE(label == "Number of patients")) "Patientenzahl standortübergreifend nicht bestimmbar" else if (!is.finite(total)) "N fehlt oder ist maskiert" else if (!total) "Keine Fälle" else "auswertbar",
    quantiles_and_ci = "Stationsmediane siehe Metaanalyse"
  )
}

# Estimate each distinct set of quartiles once. The same summary can recur in
# different FAS or strata. A failed fit only affects that summary.
cohortMedianSE <- function(q1, median, q3, size) {
  warning_text <- ""
  estimate <- tryCatch(withCallingHandlers(
    metamedian::qe(q1.g1 = q1, med.g1 = median, q3.g1 = q3, n.g1 = size, pool_studies = FALSE),
    warning = function(w) {
      warning_text <<- conditionMessage(w)
      invokeRestart("muffleWarning")
    }
  ), error = function(e) NULL)
  if (is.null(estimate) || !isTRUE(is.finite(estimate$sei) & estimate$sei > 0)) {
    return(list(NA_real_, "Standardfehler nicht schätzbar"))
  }
  if (q1 == median || median == q3) warning_text <- "zwei gleiche Quartilswerte"
  if (nzchar(warning_text)) warning_text <- paste("QE-Warnung:", warning_text)
  list(unname(estimate$sei), warning_text)
}

# With one ward per site the two random intercepts have identical design
# matrices. Only their combined variance can be estimated.
medianMetaAnalysis <- function(site, ward, medians, se) {
  nested <- anyDuplicated(site) > 0L
  model <- if (nested) ~ 1 | site / ward else ~ 1 | site
  fit <- metafor::rma.mv(
    yi = medians, V = se^2, random = model, data = data.frame(site, ward),
    method = "REML", test = "z", level = 95
  )
  # With correlated estimates the GLS weights are row sums, not the diagonal.
  list(
    location = as.numeric(fit$b), lower = fit$ci.lb, upper = fit$ci.ub,
    weight = unname(stats::weights(fit, type = "rowsum")),
    status = if (nested) "REML · Station im Standort" else "REML · eine Station je Standort"
  )
}

cohortMedianFit <- function(site, ward, medians, se) {
  usable <- which(is.finite(se))
  fit <- if (data.table::uniqueN(site[usable]) >= 2L) {
    tryCatch(
      medianMetaAnalysis(site[usable], ward[usable], medians[usable], se[usable]),
      error = function(e) list(status = paste("Modell nicht schätzbar:", conditionMessage(e)))
    )
  } else {
    list(status = "Weniger als zwei auswertbare Standorte")
  }
  weights <- rep(NA_real_, length(site))
  if (is.null(fit$weight)) return(list(weights, NA_real_, NA_real_, NA_real_, fit$status))
  weights[usable] <- fit$weight
  list(weights, fit$location, fit$lower, fit$upper, fit$status)
}

cohortMedianInterval <- function(location, lower, upper, dates) {
  display <- function(value) {
    result <- sprintf("%.6g", value)
    if (any(dates)) result[dates] <- formatCohortTime(value[dates])
    result
  }
  result <- sprintf("%s [%s; %s]", display(location), display(lower), display(upper))
  result[!is.finite(location) | !is.finite(lower) | !is.finite(upper)] <- NA_character_
  result
}

# Only declared median rows enter this table. Keep the original N and
# quartiles visible even when the station cannot contribute to a fit.
cohortMedianContributions <- function(contributions, keys) {
  fields <- c(keys, "site", "ward", "N", "Q1", "Median", "Q3")
  x <- contributions[, ..fields]
  x[, group_id := .GRP, by = keys]
  dates <- x$metric %in% cohortDateMetrics
  x[, `:=`(
    size = cohortCount(N), q1 = cohortStatisticValue(Q1, dates),
    median_value = cohortStatisticValue(Median, dates), q3 = cohortStatisticValue(Q3, dates)
  )]
  x[, reason := data.table::fcase(
    N %in% "<5", "N ist maskiert",
    !is.finite(size), "N fehlt oder ist ungültig",
    size == 0, "Keine auswertbaren Fälle",
    size < 5, "N ist kleiner als 5",
    !is.finite(q1) | !is.finite(median_value) | !is.finite(q3), "Quartile fehlen oder sind nicht numerisch",
    q1 > median_value | median_value > q3, "Quartile in falscher Reihenfolge",
    q1 == q3, "Keine Streuung zwischen Q1 und Q3",
    default = ""
  )]
  x[, `:=`(
    se = NA_real_, weight = NA_real_, location = NA_real_, lower = NA_real_, upper = NA_real_,
    status = "Weniger als zwei auswertbare Standorte"
  )]
  x[, possible := data.table::uniqueN(site[reason == ""]) >= 2L, by = group_id]
  if (any(x$possible)) {
    if (
      !requireNamespace("metamedian", quietly = TRUE) || !requireNamespace("metafor", quietly = TRUE) ||
      !"pool_studies" %in% names(formals(metamedian::qe))
    ) {
      x[possible == TRUE, status := "R-Pakete metamedian und metafor erforderlich"]
      message("Für die Mediananalyse bitte metamedian und metafor installieren.")
    } else {
      x[possible & reason == "", c("se", "reason") := cohortMedianSE(q1, median_value, q3, size),
        by = .(q1, median_value, q3, size)
      ]
      x[possible == TRUE, c("weight", "location", "lower", "upper", "status") :=
        cohortMedianFit(site, ward, median_value, se), by = group_id]
    }
  }
  x[, `:=`(
    K = data.table::uniqueN(site[is.finite(weight)]), wards = sum(is.finite(weight)),
    flagged = any(is.finite(weight) & nzchar(reason))
  ), by = group_id]
  x[, estimate_ci := cohortMedianInterval(location, lower, upper, dates)]
  x[flagged & !is.na(estimate_ci), estimate_ci := paste(estimate_ci, "· QE-Warnung")]
  x[is.finite(weight) & reason == "", reason := "Einbezogen"]
  x[, c("group_id", "size", "q1", "median_value", "q3", "possible", "flagged") := NULL]
  x
}
