# Shared by the package export and the standalone HTML renderer.
cohortTemplates <- c(
  released = "Tabelle_INTERPOLARweite_Kohortenbeschreibung_2.3.0_v20.xlsx",
  review = "Tabelle_INTERPOLARweite_Kohortenbeschreibung_2.4.0_v21.xlsx"
)

selectCohortTemplate <- function(directory) {
  files <- list.files(directory, pattern = "[.]xlsx$", full.names = TRUE, ignore.case = TRUE)
  files <- files[utils::file_test("-f", files) & !startsWith(basename(files), "~$")]
  if (!length(files)) stop("No Excel cohort template found in ", directory, call. = FALSE)
  sort(files, method = "radix")[[length(files)]]
}

# Preserve Excel row numbers. Characteristic is labelled in the title row;
# statistics, rule text and calculation fields have their headers in row 4.
readCohortSheet <- function(workbook, sheet_name, required) {
  sheet <- openxlsx::read.xlsx(
    workbook,
    sheet = sheet_name, colNames = FALSE,
    skipEmptyRows = FALSE, skipEmptyCols = FALSE
  )
  if (is.null(sheet) || nrow(sheet) < 5L) stop("Missing data rows in ", sheet_name, " in ", workbook)
  headers <- as.character(sheet[4L, ])
  headers[which(as.character(sheet[1L, ]) == "Characteristic")] <- "Characteristic"
  for (field in required) {
    matches <- sum(headers == field, na.rm = TRUE)
    if (matches != 1L) {
      stop(if (matches == 0L) "Missing column " else "Duplicate column ", field,
        " on sheet ", sheet_name, " in ", workbook,
        call. = FALSE
      )
    }
  }
  names(sheet) <- headers
  sheet
}

# The compact worksheet substitutes a single placeholder for a block of
# overall, age and gender strata. Metric IDs are not compact worksheet rows.
readCohortViewerRules <- function(workbook) {
  counts <- c("Missing Information", "N", "n")
  rule_headers <- c(
    "Missing Information — Cases without an evaluable value",
    "N — Cases with an evaluable value, unless stated otherwise",
    "n — Cases meeting the criterion, or the MRP total where indicated"
  )
  compact <- readCohortSheet(workbook, "IP-weite Population (lokal)", c("Characteristic", rule_headers))
  # openxlsx can return LibreOffice's XML line-feed entity literally.
  compact[rule_headers] <- lapply(compact[rule_headers], function(text) gsub("&#10;", "\n", text, fixed = TRUE))
  expanded <- readCohortSheet(
    workbook, "IP-weit (lokal expandiert)",
    c("Characteristic", "Metric ID", "Gender group", "Age group", counts)
  )
  sources <- integer(nrow(expanded))
  strata <- character(nrow(expanded))
  rules <- list()
  cursor <- 5L
  for (row in seq.int(5L, nrow(compact))) {
    label <- compact[["Characteristic"]][row]
    block <- !is.na(label) && startsWith(label, "[…]")
    source <- if (block) row - 1L else row
    if (block) {
      # The last subgroup is age group 3 within gender group 3.
      last <- which(expanded[["Metric ID"]] == expanded[["Metric ID"]][cursor] &
        expanded[["Gender group"]] == 3 & expanded[["Age group"]] == 3 & seq_len(nrow(expanded)) >= cursor)[1L]
      if (is.na(last) || !identical(expanded[["Characteristic"]][cursor], "Overall")) {
        stop("Invalid subgroup block at compact row ", row)
      }
    } else {
      last <- cursor
      if (!identical(label, expanded[["Characteristic"]][cursor])) stop("Cohort worksheet label mismatch at row ", row)
    }
    for (index in seq.int(cursor, last)) {
      if (is.na(expanded[["Metric ID"]][index])) next
      sources[index] <- source
      age <- as.integer(expanded[["Age group"]][index])
      gender <- as.integer(expanded[["Gender group"]][index])
      filters <- c(
        c("", "pat_gender = male", "pat_gender = female", "pat_gender in {other, unknown}")[gender + 1L],
        c("", "18 <= age <= 40", "41 <= age <= 64", "age >= 65")[age + 1L]
      )
      strata[index] <- paste(filters[nzchar(filters)], collapse = " AND ")
      fields <- as.character(compact[source, rule_headers])
      enabled <- as.character(expanded[index, counts]) %in% "x"
      if (any(is.na(fields[enabled])) || any(!grepl("\n---\n", fields[enabled], fixed = TRUE))) {
        stop("Missing counting rule at compact row ", source)
      }
      notes <- stats::setNames(as.list(fields), counts)
      # Metric 328: the first completed MedA occurred in the hospital case.
      if (expanded[["Metric ID"]][index] == 328L) notes[["Proportion (estimate)"]] <- notes[["n"]]
      rules[[as.character(source)]] <- notes
    }
    cursor <- last + 1L
  }
  if (cursor != nrow(expanded) + 1L) stop("Unmapped expanded cohort rows")
  list(rows = sources, filters = strata, texts = rules)
}
