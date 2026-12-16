# Restricted likelihood for an intercept-only random-effects model. Compare
# the boundary explicitly: optimize() only searches the open interval.
medianMetaAnalysis <- function(medians, variances) {
  k <- length(medians)
  stopifnot(k == length(variances), k > 0L, all(is.finite(medians)))
  if (k == 1L) return(list(location = medians, weights = 1, tau2 = NA_real_, lower = NA_real_, upper = NA_real_))
  stopifnot(all(is.finite(variances) & variances > 0))
  objective <- function(tau2) {
    weights <- 1 / (variances + tau2)
    location <- stats::weighted.mean(medians, weights)
    sum(log(variances + tau2)) + log(sum(weights)) + sum(weights * (medians - location)^2)
  }
  limit <- max(diff(range(medians))^2, max(variances))
  # Scale the search to retain precision for small variances.
  fit <- stats::optimize(function(x) objective(limit * x), c(0, 1), tol = 1e-12)
  tau2 <- if (objective(0) <= fit$objective) 0 else limit * fit$minimum
  weights <- 1 / (variances + tau2)
  location <- stats::weighted.mean(medians, weights)
  q <- sum(weights * (medians - location)^2) / (k - 1L)
  margin <- stats::qt(.975, k - 1L) * sqrt(max(1, q) / sum(weights))
  list(location = location, weights = weights, tau2 = tau2, lower = location - margin, upper = location + margin)
}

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

# One approved row per site. Keep missing inputs unknown for each statistic
# independently, including when a different statistic can still be computed.
combineCohortRow <- function(contributions, expected, label = contributions$Characteristic[1L]) {
  stopifnot(!anyDuplicated(contributions$site))
  sizes <- cohortCount(contributions$N)
  counts <- cohortCount(contributions$n)
  missing <- cohortCount(contributions[["Missing Information"]])
  total <- sum(sizes)
  events <- sum(counts)
  moments <- poolCohortMoments(sizes, cohortNumber(contributions$Mean), cohortNumber(contributions$SD))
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
    N = total, n = events, missing = sum(missing), proportion = ratio, mean = moments$mean, sd = moments$sd,
    proportion_status = if (!any(nzchar(contributions[["Proportion (estimate)"]]))) "nicht anwendbar" else if (is.finite(ratio)) "auswertbar" else "Zähler oder Nenner fehlt, ist maskiert oder ungültig",
    mean_status = if (is.finite(moments$mean)) "auswertbar" else "nicht berechnet",
    sd_status = if (is.finite(moments$sd)) "auswertbar" else "nicht berechnet",
    count_status = if (isTRUE(label == "Number of patients")) "Patientenzahl standortübergreifend nicht bestimmbar" else if (!is.finite(total)) "N fehlt oder ist maskiert" else if (!total) "Keine Fälle" else "auswertbar",
    quantiles_and_ci = "nicht berechnet – Verfahren nicht verfügbar"
  )
}

cohortMedianContributions <- function(contributions) {
  x <- data.table::copy(contributions)
  x[, median_value := cohortNumber(Median)]
  x[, variance := cohortNumber(bootstrap_variance)]
  x[, reason := data.table::fcase(
    !is.finite(median_value), "Median fehlt",
    !is.finite(cohortCount(N)) | cohortCount(N) == 0, "N fehlt, ist maskiert oder null",
    !is.finite(variance) | variance <= 0, "Schätzvarianz fehlt oder ist nicht positiv",
    !is.finite(cohortCount(bootstrap_valid)) | cohortCount(bootstrap_valid) < 2, "Gültige Ziehungen fehlen",
    method_status != "approved" | is.na(method_status), "Verfahren nicht bestätigt",
    default = "verwendbar"
  )]
  usable <- which(x$reason == "verwendbar")
  k <- length(usable)
  x[, weight := NA_real_]
  fit <- list(location = NA_real_, tau2 = NA_real_, lower = NA_real_, upper = NA_real_)
  if (k) {
    fit <- medianMetaAnalysis(x$median_value[usable], x$variance[usable])
    x[usable, weight := fit$weights]
  }
  x[, .(site, N, median_value, variance, bootstrap_valid, method_status, reason, weight,
    K = k,
    location = fit$location, tau2 = fit$tau2, lower = fit$lower, upper = fit$upper,
    status = c("nicht schätzbar", "nur Standortwert", "explorativ", "REML, modifiziertes Knapp-Hartung-KI")[min(k + 1L, 4L)]
  )]
}
