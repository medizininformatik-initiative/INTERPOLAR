# Use an isolated LibreOffice instance to update a copy of the workbook.
fillCohortTemplate <- function(template, updates, path, assets) {
  executable <- Sys.which("soffice")
  if (Sys.info()[["sysname"]] == "Darwin") executable <- "/Applications/LibreOffice.app/Contents/MacOS/soffice"
  if (!file.exists(executable)) stop("LibreOffice fehlt für die Befüllung von Blatt 3.")
  root <- dirname(normalizePath(executable))
  jar <- file.path(root, "classes", "libreoffice.jar")
  native <- root
  if (Sys.info()[["sysname"]] == "Darwin") {
    jar <- file.path(root, "../Resources/java/libreoffice.jar")
    native <- file.path(root, "../Frameworks")
  }
  profile <- tempfile("cohort-uno-")
  dir.create(profile, mode = "0700")
  on.exit(unlink(profile, recursive = TRUE))
  temporary <- file.path(profile, "result.xlsx")
  if (!file.copy(template, temporary)) stop("Cannot copy cohort template")
  stopifnot(
    !anyDuplicated(updates$cell), all(grepl("^[E-K][0-9]+$", updates$cell)),
    !any(grepl("[\t\r\n]", updates$value))
  )
  data.table::fwrite(updates, file.path(profile, "values.tsv"), sep = "\t", quote = FALSE, col.names = FALSE)
  args <- c(paste0("-Djava.library.path=", native), "-cp", jar, file.path(assets, "FillCohort.java"), executable, profile)
  status <- system2("java", shQuote(args), timeout = 90)
  if (status != 0L) stop("LibreOffice could not fill the workbook")
  stage <- tempfile(tmpdir = dirname(path), fileext = ".xlsx")
  on.exit(unlink(stage), add = TRUE)
  if (!identical(openxlsx::getSheetNames(template), openxlsx::getSheetNames(temporary))) stop("Blattstruktur verändert")
  if (!file.copy(temporary, stage) || !file.rename(stage, path)) stop("Cannot publish ", path)
  invisible(path)
}

# V20 has three extra ward-type rows, omits the death block and has a
# shorter closing section. Check every mapped label before using it.
cohortTemplateUpdates <- function(workbook, totals, medians) {
  if (!basename(workbook) %in% cohortTemplates) stop("Blattzuordnung für diese Vorlagenversion fehlt")
  read <- function(sheet) openxlsx::read.xlsx(workbook, sheet, colNames = FALSE, skipEmptyRows = FALSE, skipEmptyCols = FALSE)
  compact <- read(1L)
  output <- read(3L)
  source <- c(5:18, 19:63, 66:360, 371:373)
  target <- c(5:18, 22:66, 67:361, 362:364)
  if (basename(workbook) == cohortTemplates[["review"]]) {
    source <- c(source, 374L)
    target <- c(target, 365L)
  }
  if (!identical(trimws(compact[source, 1]), trimws(output[target, 1]))) stop("Abweichende Zeilen in Blatt 3")
  if (!identical(as.character(output[4, 5:11]), c(
    "Missing Information", "N [unweighted]", "n [unweighted]",
    "Proportion (95% CI) [unweighted]", "Proportion (95% CI) [weighted]",
    "Median (95% CI) [weighted]", "Mean (95% CI) [weighted]"
  ))) stop("Abweichende Spalten in Blatt 3")
  selection <- if (nrow(totals)) totals else medians
  label <- paste(selection$source[1], selection$phase[1], selection$fas[1], sep = " · ")
  if (nrow(medians)) label <- paste(label, "·", medians$input_version[1], "· Median zur Prüfung")
  if (nrow(totals) && "K_expected" %in% names(totals)) label <- paste(label, "·", max(totals$K), "von", max(totals$K_expected), "Standorten, je Merkmal siehe Gesamtkohorte")
  updates <- list(data.frame(cell = "E1", type = "text", value = label))
  # A ward median needs no site-level total. Join the two outputs by expanded row.
  values <- data.table::data.table()
  if (nrow(totals)) values <- totals[, .(excel_row, compact_row, subgroup, missing, N, n, proportion)]
  if (nrow(medians)) {
    pooled <- unique(medians[, .(excel_row, compact_row, subgroup, estimate_ci)])
    values <- if (!nrow(values)) pooled else merge(values, pooled, by = c("excel_row", "compact_row", "subgroup"), all = TRUE)
  }
  rows <- target[match(values$compact_row, source)]
  placeholders <- which(startsWith(trimws(compact[, 1]), "[…]"))
  blocks <- (values$compact_row + 1L) %in% placeholders
  # Each placeholder represents an entire expanded subgroup block.
  # Only the unstratified result fits in its single row.
  rows[blocks & nzchar(values$subgroup)] <- NA_integer_
  rows[blocks] <- rows[blocks] + 1L
  for (i in which(!is.na(rows))) {
    row <- rows[i]
    add <- function(column, value, type = "number") {
      if (!isTRUE(output[row, column] == "x") || is.na(value)) return()
      updates[[length(updates) + 1L]] <<- data.frame(cell = paste0(LETTERS[column], row), type = type, value = as.character(value))
    }
    # Do not silently interpret an unavailable or suppressed aggregate as zero.
    if (nrow(totals)) {
      add(5, values$missing[i])
      add(6, values$N[i])
      add(7, values$n[i])
      if (is.finite(values$proportion[i])) add(8, sprintf("%.6g %% (KI offen)", 100 * values$proportion[i]), "text")
    }
    if (nrow(medians)) add(10, values$estimate_ci[i], "text")
  }
  data.table::rbindlist(updates)
}

writeCohortTemplates <- function(tables, assets, target, prefix = "") {
  totals <- tables$Gesamtkohorte
  medians <- tables$SAP_Medianen_MA
  keys <- c("source", "phase", "fas", "input_version")
  if ("source" %in% names(medians)) medians <- medians[!is.na(estimate_ci)]
  total_groups <- if ("source" %in% names(totals)) unique(totals[, ..keys])
  median_groups <- if ("source" %in% names(medians)) unique(medians[, ..keys])
  groups <- unique(data.table::rbindlist(list(total_groups, median_groups)))
  for (i in seq_len(nrow(groups))) {
    key <- groups[i]
    workbook <- if (key$input_version == "2.3.0") file.path(assets, cohortTemplates[["released"]]) else selectCohortTemplate(assets)
    subset <- if (NROW(total_groups)) totals[key, on = keys, nomatch = NULL] else data.table::data.table()
    pooled <- if (NROW(median_groups)) medians[key, on = keys, nomatch = NULL] else data.table::data.table()
    updates <- cohortTemplateUpdates(workbook, subset, pooled)
    if (key$input_version == "2.4.0") key[, input_version := NULL]
    name <- gsub("[^A-Za-z0-9.-]", "_", paste(unlist(key), collapse = "_"))
    fillCohortTemplate(workbook, updates, file.path(target, paste0(prefix, "Population_", name, ".xlsx")), assets)
  }
}
