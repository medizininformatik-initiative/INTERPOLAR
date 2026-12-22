#' Locate the template directory in installed and sourced manual workflows
#' @return Path to the template directory.
cohortAssetDirectory <- function() {
  path <- system.file("extdata", package = "CohortDescription")
  if (nzchar(path)) return(path)
  file.path(
    "R-dataprocessor", "submodules", "manual_start",
    "Cohort_Description", "R-Cohort_Description", "inst", "extdata"
  )
}

# Published CSV order and corresponding fields returned by summariseCohortValues().
cohortResultFields <- c(
  "Missing Information" = "missing_information", "N" = "N", "n" = "n", "Proportion (estimate)" = "proportion",
  "Proportion (lower bound 95% CI)" = "ci_low", "Proportion (upper bound 95% CI)" = "ci_high",
  "Median" = "median", "Q1" = "q1", "Q3" = "q3", "Mean" = "mean", "SD" = "sd", "Minimum" = "min", "Maximum" = "max"
)

#' Read row labels and calculation assignments from the expanded cohort worksheet
#' @param directory Template directory containing the Excel workbook.
#' @return Labels, column headers and the calculation specification.
readCohortTemplate <- function(directory = cohortAssetDirectory()) {
  workbook <- Sys.getenv("INTERPOLAR_COHORT_WORKBOOK", unset = NA_character_)
  assets <- if (is.na(workbook)) cohortAssetDirectory() else dirname(workbook)
  sys.source(file.path(assets, "select-cohort-template.R"), envir = environment())
  if (is.na(workbook)) workbook <- selectCohortTemplate(directory)
  result_headers <- names(cohortResultFields)
  mapping_headers <- c("Metric ID", "Gender group", "Age group")
  sheet <- readCohortSheet(workbook, "IP-weit (lokal expandiert)", c("Characteristic", result_headers, mapping_headers))
  markers <- as.matrix(sheet[result_headers])
  invalid_markers <- which(row(markers) > 4L & !is.na(markers) & markers != "x" & markers != "–", arr.ind = TRUE)
  if (nrow(invalid_markers)) {
    cell <- paste0(openxlsx::int2col(match(colnames(markers)[invalid_markers[1L, "col"]], names(sheet))), invalid_markers[1L, "row"])
    stop("Invalid result marker in Excel cell ", cell, " in ", workbook, call. = FALSE)
  }
  marked <- !is.na(markers) & markers == "x"
  rows <- unname(which(rowSums(marked) > 0L))
  mapping <- sheet[mapping_headers]
  assigned_rows <- which(rowSums(!is.na(mapping)) > 0L)
  unmarked_rows <- setdiff(assigned_rows[assigned_rows > 4L], rows)
  if (length(unmarked_rows)) {
    stop("Calculation assignment without a result marker at Excel row ", unmarked_rows[1L], " in ", workbook, call. = FALSE)
  }
  mapping <- mapping[rows, , drop = FALSE]
  minimum <- c(`Metric ID` = 1L, `Gender group` = 0L, `Age group` = 0L)
  maximum <- c(`Metric ID` = .Machine$integer.max, `Gender group` = 3L, `Age group` = 3L)
  for (field in mapping_headers) {
    values <- suppressWarnings(as.numeric(mapping[[field]]))
    invalid <- which(!is.finite(values) | values != trunc(values) | values < minimum[[field]] | values > maximum[[field]])
    if (length(invalid)) {
      stop("Invalid ", field, " at Excel row ", rows[invalid[1L]], " in ", workbook,
        ". Expected an integer from ", minimum[[field]], " to ", maximum[[field]], ".",
        call. = FALSE
      )
    }
    mapping[[field]] <- as.integer(values)
  }
  labels <- trimws(sheet[["Characteristic"]], which = "right")
  labels[is.na(labels)] <- ""
  list(
    labels = labels,
    headers = c(labels[1L], result_headers),
    specification = data.table::data.table(
      excel_row = rows,
      metric_row = mapping[["Metric ID"]],
      gender_group = mapping[["Gender group"]],
      age_group = mapping[["Age group"]],
      mask = do.call(paste0, as.data.frame(1L * marked[rows, , drop = FALSE]))
    )
  )
}

#' Aggregate every specified expanded row from case-level features
#' @param cases Selected cases for one station, phase and FAS.
#' @param specification Packaged row mapping with masks from the maintained template.
#' @return Long table of cell addresses and aggregate values; no individual identifiers.
calculateCohortCells <- function(cases, specification) {
  cases <- data.table::as.data.table(cases)
  results <- vector("list", nrow(specification))
  groups <- list(
    rep(TRUE, nrow(cases)), cases$age >= 18 & cases$age <= 40,
    cases$age >= 41 & cases$age <= 64, cases$age >= 65
  )
  genders <- c("", "male", "female", "other")
  for (i in seq_len(nrow(specification))) {
    spec <- specification[i]
    row <- spec$metric_row
    selected <- groups[[spec$age_group + 1L]]
    if (spec$gender_group > 0) selected <- selected & cases$gender %in% genders[spec$gender_group + 1L]
    values <- NULL
    mrp_total <- row %in% 369:372
    if (!nrow(cases)) {
      # An entirely excluded source has no clinical feature columns.
      values <- logical()
    } else if (row %in% c(6, 7)) {
      values <- rep(TRUE, nrow(cases))
      if (row == 7) selected <- !duplicated(cases$patient_id)
    } else if (row %in% c(9, 10, 12, 13)) {
      column <- c("hospital_start", "ip_start", "hospital_end", "ip_end")[match(row, c(9, 10, 12, 13))]
      # Calculate on the UTC timeline so daylight-saving changes do not alter SD.
      values <- as.numeric(cases[[column]]) / 86400 + 25569
    } else if (row == 21) values <- cases$age
    else if (row %in% 22:24) values <- groups[[row - 20L]]
    else if (row %in% c(26:40)) {
      group <- (row - 26L) %/% 5L + 1L
      part <- (row - 26L) %% 5L
      values <- cases$gender == genders[group + 1L]
      if (part == 1L) {
        selected <- cases$gender %in% genders[group + 1L]
        values <- cases$age
      } else if (part >= 2L) selected <- groups[[part]]
    } else if (row %in% 365:372) {
      locations <- c("before_first_ip", "first_ip", "after_subsequent_ip", "after_non_ip")
      location <- locations[row - if (mrp_total) 368L else 364L]
      in_location <- cases$first_meda_location %in% location
      values <- if (mrp_total) data.table::fifelse(in_location, cases$first_meda_mrps, 0L)
      else in_location & cases$first_meda_has_mrp
    } else {
      column <- paste0("m", row)
      if (!column %in% names(cases)) stop("No calculation for local specification row ", row)
      values <- cases[[column]]
    }
    selected <- which(selected %in% TRUE)
    summary <- summariseCohortValues(values[selected], cases$patient_id[selected], seed = 1260L)
    # For a single evaluable case even the mean and quartiles reveal the individual value.
    if (summary$N < 5L) {
      summary[, `:=`(
        median = NA_real_, q1 = NA_real_, q3 = NA_real_, mean = NA_real_,
        sd = NA_real_, min = NA_real_, max = NA_real_
      )]
    }
    if (mrp_total) summary[, n := sum(values[selected])]
    mask <- strsplit(spec$mask, "", fixed = TRUE)[[1]] == "1"
    if (length(mask) != length(cohortResultFields)) stop("Invalid template result mask.")
    results[[i]] <- data.table::data.table(
      address = paste0(LETTERS[2:14][mask], spec$excel_row),
      value = as.numeric(summary[, unname(cohortResultFields[mask]), with = FALSE])
    )
  }
  data.table::rbindlist(results)
}

# Apply only to published counts. Keep the underlying analysis values numeric.
maskCohortCounts <- function(counts) {
  result <- as.character(counts)
  result[which(counts >= 1 & counts < 5)] <- "<5"
  result
}

# Format the published table using the existing worksheet labels and statistics.
writeCohortCsv <- function(template, date_rows, cells, destination, timezone) {
  rows <- as.integer(sub("^[A-Z]+", "", cells$address))
  columns <- match(substr(cells$address, 1L, 1L), LETTERS[2:14])
  values <- as.character(cells$value)
  field <- unname(cohortResultFields[columns])
  counts <- field %in% c("missing_information", "N", "n")
  values[counts] <- maskCohortCounts(cells$value[counts])
  # The estimate and either confidence bound can disclose a masked case count.
  masked_rows <- rows[field %in% c("N", "n") & values %in% "<5"]
  values[rows %in% masked_rows & field %in% c("proportion", "ci_low", "ci_high")] <- NA_character_
  dates <- rows %in% date_rows & field %in% c("median", "q1", "q3", "mean", "min", "max") & is.finite(cells$value)
  values[dates] <- format(
    as.POSIXct(round((cells$value[dates] - 25569) * 86400), origin = "1970-01-01", tz = "UTC"),
    "%Y-%m-%d %H:%M:%S",
    tz = timezone
  )
  statistics <- matrix("", length(template$labels), 13L)
  statistics[cbind(rows, columns)] <- ifelse(is.na(values), "NA", values)
  result <- data.table::as.data.table(cbind(
    template$labels[-seq_len(4L)],
    statistics[-seq_len(4L), , drop = FALSE]
  ))
  data.table::setnames(result, template$headers)
  data.table::fwrite(result, destination)
}

#' Export the complete expanded sheet for every station, period and FAS
#' @param cases Calculated case features.
#' @param wards Station configuration including display metadata.
#' @param timezone Analysis time zone.
#' @param site Site label.
#' @param directory Output directory.
#' @param source Either regular or broad_consent.
#' @return Aggregate manifest of output files and population sizes.
exportCohortDescription <- function(cases, wards, timezone, site, directory, source = "regular") {
  cases <- data.table::copy(data.table::as.data.table(cases))
  cases[, cohort_case_index := .I]
  periods <- buildCohortPeriods(wards, source, timezone)
  populations <- assignCohortPopulations(cases, periods, timezone)
  template <- readCohortTemplate()
  specification <- template$specification
  date_rows <- specification[metric_row %in% c(9L, 10L, 12L, 13L), excel_row]
  dir.create(directory, recursive = TRUE, showWarnings = FALSE)
  fas <- c(
    "FAS 1" = "fas1", "FAS 2.1" = "fas21", "FAS 2.2" = "fas22", "FAS 3" = "fas3",
    "FAS 4" = "fas4", "FAS 4.1" = "fas41", "FAS 4.2" = "fas42"
  )
  manifest <- list()
  cell_cache <- new.env(parent = emptyenv())
  for (i in seq_len(nrow(periods))) {
    period <- periods[i]
    ward <- wards[ward_name == period$ward_name]
    for (name in names(fas)) {
      file_number <- (i - 1L) * length(fas) + match(name, names(fas))
      label <- paste0(
        "File ", file_number, " of ", nrow(periods) * length(fas),
        ": ", period$ward_name, " / ", period$phase, " / ", name
      )
      runCohortStep(label, {
        selected <- populations[ward_name == period$ward_name & phase == period$phase & get(fas[[name]])]
        cache_key <- paste0("cases:", paste(sort(selected$cohort_case_index), collapse = ","))
        cells <- cell_cache[[cache_key]]
        if (is.null(cells)) {
          cells <- calculateCohortCells(selected, specification)
          cell_cache[[cache_key]] <- cells
        }
        # An ordinal prefix guarantees unique names even for sanitised ward labels.
        filename <- paste0(sprintf("%02d", i), "_", gsub(
          "[^[:alnum:]_-]", "_",
          paste(period$ward_name, period$phase, name, sep = "_")
        ), ".csv")
        admission_only <- is.na(period$period_start)
        headers <- c(
          paste(period$phase, site, period$ward_name, name, sep = " - "),
          paste(
            if (admission_only) "Hospital admission period:" else "Observation time period:",
            format(if (admission_only) period$admission_start else period$period_start, tz = timezone), "to",
            format(if (admission_only) period$admission_end else period$period_end, tz = timezone), "(end exclusive)"
          ),
          paste("Ward type:", ward$ward_type, "-", ward$department)
        )
        writeCohortCsv(template, date_rows, cells, file.path(directory, filename), timezone)
        manifest[[length(manifest) + 1L]] <- data.table::data.table(
          file = filename,
          source = source, ward = period$ward_name, phase = period$phase, fas = name,
          title = headers[1L], period = headers[2L], ward_description = headers[3L],
          definition_status = "agreed",
          cases = nrow(selected), patients = data.table::uniqueN(selected$patient_id)
        )
      })
    }
  }
  result <- data.table::rbindlist(manifest)
  published <- data.table::copy(result)
  published[, `:=`(cases = maskCohortCounts(cases), patients = maskCohortCounts(patients))]
  data.table::fwrite(published, file.path(directory, "cohort_manifest.csv"))
  result
}
