# A suppressed group contributes one to four counts. A published Other sum
# can be larger, but each individual category in it still contributes at most four.
dqaBounds <- function(parsed) {
  if (!NROW(parsed)) return(list(total_lower = NA_real_, total_upper = NA_real_, other_lower = NA_real_, other_upper = NA_real_, masked_groups = NA_integer_))
  other <- parsed$information_class == "Unterdrückte Kleingruppe"
  masked <- sum(is.na(parsed$count))
  known <- sum(parsed$count, na.rm = TRUE)
  hidden <- sum(parsed$count[other], na.rm = TRUE)
  list(
    total_lower = known + masked, total_upper = known + 4 * masked,
    other_lower = hidden + masked, other_upper = hidden + 4 * masked, masked_groups = masked
  )
}

poolDqaCategory <- function(sites, labels, counts) {
  index <- match(sites$site, labels)
  absent <- is.na(index)
  low <- counts[index]
  low[absent] <- 0
  high <- low
  high[absent] <- pmin(4, sites$other_upper[absent])
  # A larger hidden numerator requires at least that many counts in Other.
  denominator <- sites$total_lower + ifelse(absent, pmax(0, high - sites$other_lower), 0)
  lower <- low / sites$total_upper
  upper <- high / denominator
  quantiles <- function(x) stats::quantile(x, c(0, .25, .5, .75, 1), names = FALSE)
  fields <- paste0("site_share_", c("min", "q1", "median", "q3", "max"))
  c(list(
    published_count = sum(low), count_upper = sum(high),
    share_lower = sum(low) / sum(sites$total_upper), share_upper = sum(high) / sum(denominator),
    contributing_sites = length(index), exact_sites = sum(lower == upper),
    masked_groups = sum(sites$masked_groups), value_type = sites$value_type[1L]
  ), as.list(stats::setNames(c(quantiles(lower), quantiles(upper)), c(fields, paste0(fields, "_upper")))))
}

poolDqaValues <- function(elements, values) {
  if (!nrow(values)) return(list())
  keys <- c("domain", "resource", "element")
  sites <- elements[
    values_publishable == TRUE & total_lower > 0 & duplicate_value_groups == 0,
    .(domain, resource, element, site, value_type, total_lower, total_upper, other_lower, other_upper, masked_groups)
  ]
  if (!nrow(sites)) return(list())
  sites[, group_id := .GRP, by = keys]
  rows <- values[information_class != "Unterdrückte Kleingruppe"][
    sites,
    on = c(keys, "site"), nomatch = NULL, .(domain, resource, element, value, site, count, group_id)
  ]
  if (!nrow(rows)) return(list())
  # Match one category at a time instead of expanding all site/category pairs.
  groups <- split(sites, by = "group_id", sorted = FALSE)
  result <- rows[, poolDqaCategory(groups[[as.character(group_id[1L])]], site, count), by = c(keys, "value")]
  result[, numeric_pool_allowed := domain == "FHIR" & element == "enc_age_at_admission"]
  result
}
