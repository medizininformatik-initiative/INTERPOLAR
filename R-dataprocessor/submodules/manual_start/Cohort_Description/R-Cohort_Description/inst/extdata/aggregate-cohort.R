#!/usr/bin/env Rscript

# The 2.3.0 exporter shipped V19. The digest covers count_rules.json from
# v2.3.0's loadCohortRules(), parsed and re-encoded to ignore JSON whitespace.
releasedCohortRules <- function(archived) {
  if (!identical(archived$template, "Tabelle_INTERPOLARweite_Kohortenbeschreibung_v19.xlsx")) return(FALSE)
  rules <- as.character(jsonlite::toJSON(archived, auto_unbox = TRUE))
  identical(
    digest::digest(rules, algo = "sha256", serialize = FALSE),
    "e0d9602b98e5bd53a60d763c0a097aac099fda7a8a9465e6dbd4d7919a8f86be"
  )
}

# Ward reports supply medians. Only approved site totals supply other pooled statistics.
readCohortDelivery <- function(run, template, rules) {
  pattern <- "^(count_rules[.]json|(regular|broad_consent)/[^/]+[.]csv)$"
  archive_hash <- if (dir.exists(run$archive)) NA_character_ else digest::digest(file = run$archive, algo = "sha256")
  read <- function(directory, members) {
    manifests <- grep("/cohort_manifest[.]csv$", members, value = TRUE)
    if (!length(manifests)) stop("Manifest fehlt")
    checksum <- file.exists(file.path(directory, "SHA256SUMS"))
    archived <- if ("count_rules.json" %in% members) jsonlite::read_json(file.path(directory, "count_rules.json"))
    compatible <- identical(archived, rules)
    released <- releasedCohortRules(archived)
    pieces <- list()
    for (manifest in manifests) {
      root <- dirname(manifest)
      index <- data.table::fread(file.path(directory, manifest), colClasses = "character", na.strings = NULL)
      required <- c("file", "source", "ward", "phase", "fas", "period", "definition_status")
      if (
        !all(required %in% names(index)) || any(index$source != root) || anyDuplicated(index$file) ||
        any(basename(index$file) != index$file) || anyDuplicated(index, by = c("ward", "phase", "fas"))
      ) {
        stop("Manifest unvollständig oder mehrdeutig")
      }
      native <- !any(c("level", "release_status") %in% names(index))
      metadata <- c("level", "release_status", "cutoff", "data_version", "config_version", "analysis_version")
      for (key in setdiff(metadata, names(index))) index[, (key) := ""]
      for (i in seq_len(nrow(index))) {
        entry <- index[i]
        member <- file.path(root, entry$file)
        if (!member %in% members) stop("Tabelle fehlt: ", member)
        table <- data.table::fread(file.path(directory, member), colClasses = "character", na.strings = NULL)
        columns <- c(
          "Characteristic", "Missing Information", "N", "n", "Proportion (estimate)",
          "Proportion (lower bound 95% CI)", "Proportion (upper bound 95% CI)",
          "Median", "Q1", "Q3", "Mean", "SD", "Minimum", "Maximum"
        )
        if (!all(columns %in% names(table))) stop("Unvollständige Spalten: ", member)
        table <- table[, ..columns]
        table[, excel_row := .I + 4L]
        labels <- trimws(table$Characteristic)
        current_layout <- identical(labels, trimws(template$label[-(1:4)]))
        released_layout <- identical(labels, trimws(template$previous_label[-(1:4)]))
        if (!current_layout && (compatible || !released_layout)) {
          stop("Merkmalsraster weicht von der Vorlage ab")
        }
        legacy <- released && released_layout
        table <- table[template[metric > 0L], on = "excel_row", nomatch = NULL]
        table[, reported := Reduce(`|`, lapply(.SD, function(x) !is.na(x) & nzchar(x))), .SDcols = columns[-1L]]
        for (key in c(required, metadata)) data.table::set(table, j = key, value = entry[[key]])
        if (native) table[, level := "ward"]
        table[, input_version := if (legacy || (compatible && identical(rules$template, cohortTemplates[["released"]]))) {
          "2.3.0"
        } else if (compatible) "2.4.0" else ""]
        table[, site := run$group]
        table[, delivery_hash := archive_hash]
        table[, archive := run$path]
        identifiers <- c("cutoff", "period", "data_version", "config_version", "analysis_version")
        complete_metadata <- rep(all(vapply(identifiers, function(key) {
          field <- trimws(entry[[key]])
          !is.na(field) && !field %in% c("", "NA", "<5")
        }, logical(1))), nrow(table))
        table[, status := data.table::fcase(
          !phase %in% c("BS", "CRS A", "CRS B", "CRS-A", "CRS-B", "RES", "TRS") | !fas %in% c("FAS 1", "FAS 2.1", "FAS 2.2", "FAS 3", "FAS 4", "FAS 4.1", "FAS 4.2"), "Außerhalb des Analyseumfangs",
          !level %in% c("ward", "site"), "Unbekannte Auswertungsebene",
          !native & !release_status %in% "approved", "Freigabe fehlt",
          !definition_status %in% "agreed", "Definition nicht bestätigt",
          level == "site" & !complete_metadata, "Versions- oder Zeitangabe fehlt",
          rep(!checksum, .N), "Prüfsumme fehlt",
          input_version == "" | (level == "site" & !compatible), "Zählregeln fehlen oder weichen ab",
          !reported, "Merkmal nicht geliefert",
          level == "ward" & (is.na(ward) | !nzchar(trimws(ward))), "Station fehlt",
          level == "ward", "Stationswert",
          (is.finite(cohortCount(n)) & is.finite(cohortCount(N)) & nzchar(get("Proportion (estimate)")) & cohortCount(n) > cohortCount(N)), "Zähler größer als Nenner",
          default = "verwendbar"
        )]
        pieces[[length(pieces) + 1L]] <- table
      }
    }
    if (!length(pieces)) stop("Lieferung ohne Tabellen")
    data.table::rbindlist(pieces)
  }
  if (!dir.exists(run$archive)) return(readReportArchive(run$archive, pattern, read))
  members <- list.files(run$archive, recursive = TRUE)
  members <- grep(pattern, members, value = TRUE)
  if (file.exists(file.path(run$archive, "SHA256SUMS"))) {
    checks <- checkCohortFiles(run$archive)
    if (!all(checks[members] %in% "Prüfsumme stimmt überein")) stop("Fehlende oder ungültige Prüfsumme")
  }
  read(run$archive, members)
}

cohortAggregationContext <- function(assets) {
  workbook <- selectCohortTemplate(assets)
  rules <- readCohortViewerRules(workbook)
  rules$template <- basename(workbook)
  rules <- rules[c("template", "rows", "filters", "texts")]
  rules <- jsonlite::parse_json(jsonlite::toJSON(rules, auto_unbox = TRUE))
  expanded <- readCohortSheet(workbook, "IP-weit (lokal expandiert)", c("Characteristic", "Metric ID"))
  template <- data.table::data.table(
    excel_row = seq_len(nrow(expanded)), label = ifelse(is.na(expanded$Characteristic), "", expanded$Characteristic),
    metric = suppressWarnings(as.integer(expanded[["Metric ID"]])), compact_row = unlist(rules$rows),
    subgroup = unlist(rules$filters)
  )
  previous <- file.path(assets, cohortTemplates[["released"]])
  if (basename(workbook) == cohortTemplates[["review"]] && file.exists(previous)) {
    old <- readCohortSheet(previous, "IP-weit (lokal expandiert)", c("Characteristic", "Metric ID"))
    if (!identical(old[["Metric ID"]], expanded[["Metric ID"]])) stop("Incompatible cohort metric IDs")
    template[, previous_label := ifelse(is.na(old$Characteristic), "", old$Characteristic)]
  }
  list(template = template, rules = rules, expanded = expanded, assets = assets)
}

# Each delivery repeats one archive hash on all its rows. Extracted directories
# and unreadable deliveries have no hash and cannot establish a duplicate.
cohortZipExclusions <- function(rows, sites) {
  hashes <- vapply(rows, function(x) trimws(as.character(x$delivery_hash)[1L]), character(1))
  known <- !is.na(hashes) & nzchar(hashes)
  groups <- split(sites[known], hashes[known])
  exclusions <- character()
  for (group in groups[lengths(groups) > 1L]) {
    for (site in group) {
      others <- paste(setdiff(group, site), collapse = ", ")
      exclusions[site] <- paste("⚠ Ausgeschlossen – identische ZIP wie", others)
    }
  }
  exclusions
}

cohortWorkbookData <- function(runs, assets, context = cohortAggregationContext(assets), deliveries = NULL) {
  expanded <- context$expanded
  if (anyDuplicated(runs$group)) stop("Mehr als ein Lauf je Standort")
  errors <- list()

  rows <- lapply(seq_len(nrow(runs)), function(i) {
    tryCatch(
      {
        if (is.null(deliveries)) return(readCohortDelivery(runs[i, ], context$template, context$rules))
        item <- deliveries[[i]]
        if (is.null(item)) stop("Lieferung nicht lesbar")
        if (inherits(item, "error")) stop(item)
        item
      },
      error = function(e) {
        errors[[length(errors) + 1L]] <<- data.table::data.table(site = runs$group[i], archive = runs$path[i], status = conditionMessage(e))
        NULL
      }
    )
  })
  exclusions <- cohortZipExclusions(rows, runs$group)
  comparison <- data.table::rbindlist(rows)
  keys <- c("input_version", "source", "phase", "fas", "excel_row", "metric", "compact_row", "subgroup", "Characteristic")
  audit <- errors
  totals <- medians <- NULL
  if (nrow(comparison)) {
    comparison[, phase := sub("^CRS-", "CRS ", phase)]
    comparison[, duplicated_site := FALSE]
    comparison[level == "site", duplicated_site := .N > 1L, by = c("site", keys)]
    comparison[duplicated_site == TRUE, status := "Mehrere Standortgesamtwerte"]
    ward_key <- c("site", "level", "ward", keys)
    duplicates <- duplicated(comparison, by = ward_key) | duplicated(comparison, by = ward_key, fromLast = TRUE)
    comparison[level == "ward" & duplicates, status := "Mehrere Werte derselben Station"]
    # Neither folder can be assumed to own the ZIP. Keep the original values
    # visible and exclude both site totals and wards before either calculation.
    if (length(exclusions)) {
      comparison[site %in% names(exclusions), status := data.table::fifelse(
        status %in% c("verwendbar", "Stationswert"), exclusions[site], paste(exclusions[site], status, sep = " · ")
      )]
    }
    audit[[length(audit) + 1L]] <- comparison[, .(
      site, archive, source, ward, phase, fas, excel_row, Characteristic, metric, subgroup, period,
      cutoff, data_version, config_version, analysis_version, input_version, release_status, status
    )]
    combinations <- unique(comparison[, .(source, phase, fas)])
    combinations <- combinations[rep(seq_len(.N), each = nrow(runs))]
    combinations[, site := rep(runs$group, length.out = .N)]
    absent <- combinations[!comparison, on = c("source", "phase", "fas", "site")]
    if (nrow(absent)) {
      absent[, status := "Kombination nicht geliefert"]
      audit[[length(audit) + 1L]] <- absent
    }
    eligible <- comparison[status == "verwendbar"]
    if (nrow(eligible)) {
      expected <- nrow(runs)
      totals <- eligible[, combineCohortRow(.SD, expected, Characteristic[1L], metric[1L]), by = keys]
      # The template stores separate rules for missing values, N and n or the value per case.
      # Use the same first lines as the viewer, without repeating the technical notes.
      definitions <- vapply(context$rules$texts, function(fields) {
        text <- unlist(fields[c("Missing Information", "N", "n")], use.names = FALSE)
        paste(sub("\n.*", "", text[!is.na(text)]), collapse = " ")
      }, character(1))
      totals[, definition := definitions[as.character(compact_row)]]
    }
    numeric_rows <- comparison[status == "Stationswert" & expanded[["Median"]][excel_row] %in% "x"]
    if (nrow(numeric_rows)) {
      medians <- cohortMedianContributions(numeric_rows, keys)
      data.table::setorder(medians, input_version, source, phase, fas, excel_row, site, ward)
      # Use the same section path as the viewer for rows labelled "Overall".
      if (length(context$sections)) {
        previous <- attr(context$sections, "previous")
        medians[, Characteristic := {
          row <- as.character(excel_row)
          path <- if (input_version == "2.3.0") previous[[row]]
          if (!length(path)) path <- context$sections[[row]]
          if (length(path)) paste(path, collapse = " · ") else Characteristic[1L]
        }, by = .(input_version, excel_row)]
      }
    }
  }
  empty <- data.frame(Status = "Keine geeigneten freigegebenen Standortgesamtwerte")
  tables <- list(
    Lieferumfang_Pruefung = data.table::rbindlist(audit, fill = TRUE),
    Standortvergleich = if (nrow(comparison)) comparison else empty,
    Gesamtkohorte = if (NROW(totals)) totals else empty,
    SAP_Medianen_MA = if (NROW(medians)) medians else data.frame(Status = "Keine geeigneten Stationsmediane")
  )
  if (length(exclusions)) attr(tables, "zip_exclusions") <- exclusions
  tables
}

includeMissingSites <- function(tables, runs, input, target) {
  if (dir.exists(input)) {
    dirs <- list.dirs(input, recursive = FALSE, full.names = TRUE)
    dirs <- dirs[normalizePath(dirs) != normalizePath(target, mustWork = FALSE)]
    absent <- setdiff(basename(dirs), runs$group)
    if (length(absent)) {
      tables$Lieferumfang_Pruefung <- data.table::rbindlist(list(
        tables$Lieferumfang_Pruefung, data.table::data.table(site = absent, status = "Kein Kohorten-ZIP")
      ), fill = TRUE)
      if ("K_expected" %in% names(tables$Gesamtkohorte)) tables$Gesamtkohorte[, K_expected := K_expected + length(absent)]
    }
  }
  tables
}

writeCohortWorkbook <- function(tables, assets, path, prefix = "") {
  target <- dirname(path)
  if (any(vapply(tables, nrow, integer(1)) > 1048575L)) stop("Excel-Zeilengrenze überschritten. Lieferumfang eingrenzen.")
  if (!dir.exists(target) && !dir.create(target, recursive = TRUE)) stop("Cannot create output directory")
  temporary <- tempfile(tmpdir = target, fileext = ".xlsx")
  on.exit(unlink(temporary))
  # Keep numeric means numeric in the summary workbook. Date rows use the
  # adjacent timestamp instead of displaying the internal day number.
  if ("mean_timestamp" %in% names(tables$Gesamtkohorte)) {
    tables$Gesamtkohorte <- data.table::copy(tables$Gesamtkohorte)
    tables$Gesamtkohorte[!is.na(mean_timestamp), mean := NA_real_]
  }
  etlutils::writeExcelFile(tables, temporary, TRUE)
  if (!file.rename(temporary, path)) stop("Cannot publish ", path)
  message(path)
  writeCohortTemplates(tables, assets, target, prefix)
  invisible(tables)
}

if (sys.nframe() == 0L) {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) != 2L) stop("Usage: Rscript aggregate-cohort.R <input> <target>")
  assets <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L])))
  sys.source(file.path(assets, "render-cohort-html.R"), envir = environment())
  sys.source(file.path(assets, "../../../../report-inputs.R"), envir = environment())
  renderCohortInput(args[1], args[2], assets = assets)
}
