#!/usr/bin/env Rscript

# Work on published cells only. Masked counts, missing values and empty cells
# remain distinct in the report and are never imputed for a comparison.
cohortFindings <- function(table, rules = NULL) {
  findings <- list()
  if (!nrow(table)) return(list(list(row = 0L, column = "", rule = "Tabelle fehlt oder ist leer", observed = "")))
  numericCell <- function(header) {
    if (!header %in% names(table)) return(rep(NA_real_, nrow(table)))
    x <- table[[header]]
    values <- suppressWarnings(as.numeric(x))
    dates <- grepl("^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$", x)
    if (any(dates)) values[dates] <- as.numeric(as.POSIXct(x[dates], format = "%Y-%m-%d %H:%M:%S", tz = "UTC"))
    values[!is.finite(values)] <- NA_real_
    values
  }
  add <- function(indices, column, rule, fields, reference = NULL) {
    for (i in indices) {
      observed <- paste(fields, vapply(fields, function(field) table[[field]][i], character(1)), sep = " = ", collapse = ", ")
      if (!is.null(reference)) observed <- paste(observed, reference, sep = " · ")
      findings[[length(findings) + 1L]] <<- list(row = i + 4L, column = column, rule = rule, observed = observed)
    }
  }
  for (field in c("N", "n", "Missing Information")) {
    x <- numericCell(field)
    add(which(x < 0 | x != floor(x)), field, "Anzahl muss eine nichtnegative ganze Zahl sein", field)
  }
  denominator <- numericCell("N")
  count <- numericCell("n")
  missing <- numericCell("Missing Information")
  labels <- trimws(table[["Characteristic"]])
  cases <- match("Number of cases", labels)
  patients <- match("Number of patients", labels)
  if (isTRUE(denominator[patients] > denominator[cases])) {
    add(patients, "N", "Patientenzahl übersteigt Fallzahl", "N", paste("Fälle =", denominator[cases]))
  }
  # MRP totals count events. Only rows with a proportion count cases in n.
  proportion <- "Proportion (estimate)"
  if (proportion %in% names(table)) {
    applicable <- nzchar(table[[proportion]]) & !is.na(table[[proportion]])
    add(which(applicable & count > denominator), "n", "Zähler übersteigt Nenner", c("n", "N"))
  }
  for (field in grep("^Proportion ", names(table), value = TRUE)) {
    x <- numericCell(field)
    add(which(x < 0 | x > 1), field, "Anteil außerhalb von 0 bis 1", field)
  }
  # Only known whole-cohort denominators, never subgroups or conditional populations.
  if (is.finite(denominator[cases])) {
    whole <- labels %in% c(
      "Male gender", "Female gender", "Gender divers or unknown",
      "Different INTERPOLAR wards", "All INTERPOLAR wards (including duplicates)"
    ) |
      startsWith(labels, "Days until admission to first INTERPOLAR ward")
    add(
      which(whole & denominator + missing != denominator[cases]), "N",
      "N und fehlende Fälle ergeben zusammen eine andere Fallzahl", c("N", "Missing Information"),
      paste("Fälle =", denominator[cases])
    )
  }
  fields <- c("Minimum", "Q1", "Median", "Q3", "Maximum")
  for (i in seq_len(length(fields) - 1L)) {
    left <- numericCell(fields[i])
    for (j in seq.int(i + 1L, length(fields))) {
      right <- numericCell(fields[j])
      add(which(left > right), fields[j], paste(fields[i], "größer als", fields[j]), fields[c(i, j)])
      left[!is.na(right)] <- NA_real_
    }
  }
  average <- numericCell("Mean")
  for (field in c("Minimum", "Maximum")) {
    bound <- numericCell(field)
    invalid <- if (field == "Minimum") average < bound else average > bound
    add(which(invalid), "Mean", "Mittelwert außerhalb der Spannweite", c("Mean", field))
  }
  add(which(numericCell("SD") < 0), "SD", "Negative Standardabweichung", "SD")
  minimum <- numericCell("Minimum")
  add(
    which(startsWith(labels, "Days until admission to first INTERPOLAR ward") & minimum < 0),
    "Minimum", "Negative Dauer bis zur Stationsaufnahme", "Minimum"
  )
  wards <- match(c("Different INTERPOLAR wards", "All INTERPOLAR wards (including duplicates)"), labels)
  add(wards[which(minimum[wards] < 1)], "Minimum", "Weniger als eine Station", "Minimum")
  for (field in c(fields, "Mean")) {
    x <- numericCell(field)
    if (isTRUE(x[wards[1]] > x[wards[2]])) {
      add(wards[1], field, "Mehr verschiedene Stationen als Stationsaufenthalte", field, paste("Alle =", x[wards[2]]))
    }
  }
  # Compact worksheet numbers are meaningful only with the shared V19–V21 mapping.
  if (!is.null(rules$template) && grepl("_v(19|20|21)[.]xlsx$", rules$template) && length(rules$rows) == nrow(table) + 4L) {
    source <- unlist(rules$rows)[-(1:4)]
    stratum <- unlist(rules$filters)[-(1:4)]
    # The compact sheet lists the hospital duration strata separately (43–61), whereas
    # all first-ward duration strata map to row 62. Match by the same filter.
    comparison_source <- source
    comparison_source[source %in% 43:61] <- 43L
    lookup <- paste(comparison_source, stratum)
    compare <- function(a, b, field, reference = field, operator = "<=", rule, same_cases = FALSE) {
      rows <- which(source %in% a)
      other <- match(paste(b[match(source[rows], a)], stratum[rows]), lookup)
      if (same_cases) {
        # Equal N alone cannot establish that the same cases contributed.
        keep <- which(denominator[rows] > 0 & denominator[rows] == denominator[other] &
          missing[rows] == 0 & missing[other] == 0)
        rows <- rows[keep]
        other <- other[keep]
      }
      x <- numericCell(field)[rows]
      y <- numericCell(reference)[other]
      invalid <- switch(operator,
        "<=" = x > y,
        ">=" = x < y,
        "<" = x >= y,
        "=" = x != y
      )
      for (j in which(invalid)) {
        add(rows[j], field, rule, field, paste("Zeile", other[j] + 4L, reference, "=", table[[reference]][other[j]]))
      }
    }
    for (field in c(fields, "Mean")) {
      compare(c(9, 10), c(12, 13), field, operator = "<", rule = "Aufnahme liegt nicht vor Entlassung", same_cases = TRUE)
      compare(62, 43, field, rule = "Stationsdauer übersteigt Krankenhausdauer", same_cases = TRUE)
    }
    add(which(source %in% c(43:61, 62) & minimum <= 0), "Minimum", "Verweildauer nicht positiv", "Minimum")
    compare(67, 71, "n", rule = "Mehr Fälle mit vollständiger als mit dreistelliger Diagnose")
    # An evaluable hospital stay can have zero matching ICD categories.
    compare(73, 71, "N", "n", ">=", "Mehr Fälle mit dreistelliger Diagnose als auswertbare Aufenthalte")
    if (endsWith(rules$template, "_v21.xlsx")) {
      # ICD uses the hospital stay. Both ATC counts share the MedA assessment period.
      compare(c(69, 87), c(73, 89), "N", "N", "=", "Abweichende Fallzahl bei Zählmerkmalen")
    } else {
      compare(69, 67, "N", "N", "=", "Unterschiedliche Fallzahlen für die Prüfung endständiger ICD-Codes")
      compare(c(87, 89), c(84, 84), "N", "n", "=", "ATC-Bezugsgruppe prüfen")
    }
    compare(78, 71, "N", "n", "<=", "Mehr Fälle mit Charlson-Score als mit interpretierbarer Diagnose")
    # Age-by-gender rows use the age group as their denominator. Compare
    # across gender blocks for a fixed age group, not adjacent age rows.
    categories <- list(22:24, c(26, 31, 36), c(28, 33, 38), c(29, 34, 39), c(30, 35, 40))
    for (group in categories) {
      indices <- match(group, source)
      if (anyNA(indices)) next
      for (field in c("N", "Missing Information")) {
        x <- numericCell(field)[indices]
        if (length(unique(x[is.finite(x)])) > 1L) {
          add(
            indices[1L], field, "Abweichende Bezugsgrößen innerhalb der Kategorien", field,
            paste("Zeilen", paste(indices + 4L, collapse = ", "))
          )
        }
      }
      if (
        all(is.finite(count[indices])) && length(unique(denominator[indices])) == 1L &&
        isTRUE(sum(count[indices]) != denominator[indices[1L]])
      ) {
        add(
          indices[1L], "n", "Summe der Kategorien weicht von N ab", c("N", "n"),
          paste("Zeilen", paste(indices + 4L, collapse = ", "), "· Summe =", sum(count[indices]))
        )
      }
    }
    overall <- match(paste(source, ""), lookup)
    subset_rows <- which(nzchar(stratum) & denominator > denominator[overall])
    for (j in subset_rows) {
      add(j, "N", "Untergruppe größer als Gesamtgruppe", "N", paste("Zeile", overall[j] + 4L, "N =", denominator[overall[j]]))
    }
    any_atc <- seq(93L, 158L, 5L)
    compare(c(84, any_atc + 2L), c(82, any_atc), "n", rule = "Mehr Fälle mit siebenstelligem ATC als mit beliebigem ATC")
    for (field in c("N", "Missing Information")) {
      compare(c(any_atc, any_atc + 2L), rep(c(82, 84), each = length(any_atc)), field, operator = "=", rule = "ATC-Bezugsgruppen unterscheiden sich")
    }
  }
  findings
}


encodeCohortRows <- function(data) {
  json <- jsonlite::toJSON(data, na = "null")
  base64enc::base64encode(memCompress(charToRaw(enc2utf8(json)), type = "gzip"))
}

# Older exports have no overlap counts. Never interpret an absent count as zero.
readCohortExclusions <- function(path) {
  if (!file.exists(path) || !file.size(path)) return(NULL)
  counts <- tryCatch(data.table::fread(path, colClasses = "character"), error = function(e) NULL)
  if (!all(c("check", "count") %in% names(counts)) || anyDuplicated(counts$check)) return(NULL)
  rows <- counts[check %in% c(
    "patients_before_overlap_check", "cases_before_overlap_check", "overlap_excluded_patients",
    "overlap_direct_cases", "overlap_additional_cases", "overlap_unassessable_cases",
    "overlap_excluded_fas1_cases", "overlap_additional_fas1_cases"
  ) & grepl("^(<5|0|[5-9]|[1-9][0-9]+)$", count)]
  if (nrow(rows)) as.list(stats::setNames(rows$count, rows$check))
}

readCohortTables <- function(source_dirs, allow_missing = FALSE, rules = NULL, review_context = NULL) {
  views <- list()
  exclusions <- list()
  members <- character()
  for (directory in source_dirs) {
    manifest_path <- file.path(directory, "cohort_manifest.csv")
    if (allow_missing && !file.exists(manifest_path)) next
    manifest <- data.table::fread(manifest_path, colClasses = "character")
    if (
      !nrow(manifest) || anyNA(manifest$file) || anyDuplicated(manifest$file) ||
      any(basename(manifest$file) != manifest$file | !endsWith(manifest$file, ".csv"))
    ) {
      stop("Invalid cohort manifest: ", manifest_path, call. = FALSE)
    }
    tables <- file.path(directory, manifest$file)
    quality_file <- file.path(directory, "cohort_quality.csv")
    exclusions[[basename(directory)]] <- readCohortExclusions(quality_file)
    members <- c(members, manifest_path, tables, quality_file)
    for (index in seq_len(nrow(manifest))) {
      table <- if (allow_missing && !file.exists(tables[index])) {
        data.table::data.table(Characteristic = character())
      } else {
        data.table::fread(tables[index], colClasses = "character", na.strings = NULL)
      }
      selection <- as.list(manifest[index, .(source, ward, phase, fas, title, period, ward_description)])
      selection$definition <- manifest$definition_status[index]
      if (!is.null(review_context)) checkCohortReviewInput(table, review_context, tables[index])
      views[[length(views) + 1L]] <- list(
        selection = selection,
        file = paste(basename(directory), manifest$file[index], sep = "/"),
        headers = as.list(names(table)),
        findings = cohortFindings(table, rules),
        rows = encodeCohortRows(as.matrix(table))
      )
    }
  }
  list(views = views, members = members, exclusions = exclusions)
}

checkCohortFiles <- function(directory) {
  path <- file.path(directory, "SHA256SUMS")
  if (!file.exists(path)) return(c(SHA256SUMS = "Prüfsummendatei fehlt"))
  entries <- readLines(path, warn = FALSE)
  pattern <- "^[0-9a-f]{64}  ((regular|broad_consent)/[^/]+[.]csv|count_rules[.]json|run_summary[.]csv|README[.]txt)$"
  if (!length(entries) || any(!grepl(pattern, entries))) stop("Invalid SHA256SUMS", call. = FALSE)
  files <- substring(entries, 67L)
  if (anyDuplicated(files)) stop("Duplicate paths in SHA256SUMS", call. = FALSE)
  expected <- substr(entries, 1L, 64L)
  stats::setNames(vapply(seq_along(files), function(index) {
    csv <- file.path(directory, files[index])
    if (!file.exists(csv)) return("Datei fehlt")
    if (digest::digest(file = csv, algo = "sha256") != expected[index]) return("Prüfsumme weicht ab")
    "Prüfsumme stimmt überein"
  }, character(1)), files)
}

loadCohortRules <- function(asset_dir) {
  sys.source(file.path(asset_dir, "select-cohort-template.R"), envir = environment())
  workbook <- Sys.getenv("INTERPOLAR_COHORT_WORKBOOK", unset = NA_character_)
  if (is.na(workbook)) workbook <- selectCohortTemplate(asset_dir)
  c(list(template = basename(workbook)), readCohortViewerRules(workbook))
}

# The CSV retains worksheet rows but not indentation. Keep the heading path
# separate from the archived counting rules and validate labels in the viewer.
cohortSectionPaths <- function(workbook, template, sheet = "IP-weit (lokal expandiert)") {
  indent <- integer(nrow(template))
  for (style in openxlsx::loadWorkbook(workbook)$styleObjects) {
    if (style$sheet != sheet || is.null(style$style$indent)) next
    rows <- style$rows[style$cols == 1L]
    indent[rows] <- as.integer(style$style$indent)
  }
  # Subgroup headings can have the same indentation as the measurement.
  # Keep the outline intact until the next metric, including nested lab blocks.
  metric <- template$metric
  labels <- trimws(template$label)
  repeated <- duplicated(metric) | duplicated(metric, fromLast = TRUE)
  outline <- integer()
  group <- integer()
  single <- integer()
  sections <- list()
  previous <- trimws(template$previous_label)
  previous_paths <- list()
  for (row in which(nzchar(labels) & template$excel_row >= 5L)) {
    if (is.na(metric[row])) {
      single <- integer()
      if (isTRUE(metric[row - 1L] == metric[row + 1L])) {
        group <- row
      } else {
        group <- integer()
        outline <- c(outline[indent[outline] < indent[row]], row)
      }
      path <- c(outline, group)
    } else if (repeated[row]) {
      path <- c(outline, group, row)
    } else {
      # A value row can itself be the parent of other values (e.g. gender).
      # Independent measures after an expanded block must not inherit its last subgroup.
      if (isTRUE(repeated[row - 1L]) && !is.na(metric[row - 1L])) {
        outline <- integer()
        group <- integer()
      }
      single <- c(single[indent[single] < indent[row]], row)
      path <- c(outline, single)
    }
    sections[[as.character(row)]] <- labels[path]
    if (length(previous) && any(labels[path] != previous[path])) previous_paths[[as.character(row)]] <- previous[path]
  }
  if (length(previous_paths)) attr(sections, "previous") <- previous_paths
  sections
}

writeCohortHTML <- function(views, output_context, path, checks = NULL, asset_dir = NULL, rules = loadCohortRules(asset_dir), origin = NULL, deliveries = NULL, tables = NULL, context = NULL, exclusions = NULL) {
  html <- cohortHTMLTemplate
  # Escape markup inside the JSON script element, including any closing script tag.
  report <- list(run = output_context, views = views, checks = as.list(checks), countRules = rules)
  report$origin <- origin
  report$deliveries <- deliveries
  report$exclusions <- exclusions
  report$sections <- context$sections
  report$previousSections <- attr(context$sections, "previous")
  if (!is.null(context$review)) {
    report$review <- context$review
    html[html == "// cohort-review"] <- paste(readLines(file.path(context$assets, "cohort-review.js"), encoding = "UTF-8"), collapse = "\n")
  }
  if (!is.null(tables)) {
    html[html == "// cohort-summary"] <- paste(readLines(file.path(context$assets, "cohort-summary.js"), encoding = "UTF-8"), collapse = "\n")
    report$tables <- lapply(tables, function(table) {
      json <- jsonlite::toJSON(table, dataframe = "columns", digits = NA, na = "null")
      list(rows = base64enc::base64encode(memCompress(charToRaw(enc2utf8(json)), type = "gzip")))
    })
  }
  data <- jsonlite::toJSON(report, auto_unbox = TRUE, null = "null")
  # Include runs, site selections, delivered values and definitions, independent of the HTML filename.
  comment_id <- digest::digest(enc2utf8(data), algo = "sha256", serialize = FALSE)
  html[html == "// comment-source"] <- sprintf("report.commentId = '%s';", comment_id)
  data <- gsub("<", "\\\\u003c", data)
  html[html == "__COHORT_DATA__"] <- data
  writeLines(enc2utf8(html), path, useBytes = TRUE)
  invisible(report)
}

cohortCommentCsvScript <- r"---(
function commentKey(target) {
  return JSON.stringify([deliveries[target.selection.site]?.run ?? report.run, ...fields.map(([field]) => target.selection[field]),
    target.type, target.row, target.column, target.review?.sheet, target.review?.address]);
}

// Quote every field. Make the spreadsheet formula guard reversible, including
// a literal apostrophe typed before a formula-like comment.
const csvGuard = /^'*(?:\s*[=+@-]|[\t\r\n])/;
function csvField(value) {
  value = String(value);
  if (csvGuard.test(value)) value = "'" + value;
  return '"' + value.replaceAll('"', '""') + '"';
}

const selectionHeaders = fields.map(([, title]) => title);
const legacyHeader = report.review
  ? reviewCommentHeader(selectionHeaders)
  : ['Lauf', ...selectionHeaders, 'Zieltyp', 'Excel-Zeile', 'Spalte', 'Zellwert', 'Kommentar'];

const commentHeader = [...legacyHeader.slice(0, -1), 'Ausleitung', 'Kürzel', 'Eintrag', 'Kommentar'];

function commentFields(target) {
  const selection = fields.map(([field]) => target.selection[field] ?? '');
  if (target.review) return reviewCommentFields(target, selection);
  return [deliveries[target.selection.site]?.run ?? report.run, ...selection,
    target.type, target.row, target.column, target.value];
}

function recordKey(target, reviewer, kind) {
  return JSON.stringify([commentKey(target), reviewer, kind]);
}

function commentCsv(entries) {
  const rows = [commentHeader];
  for (const {target, reviewer, kind, text} of entries.values()) {
    rows.push([...commentFields(target), report.commentId, reviewer, kind, text]);
  }
  // An empty snapshot after deleting the last comment still belongs to one report.
  if (rows.length === 1) rows.push([...Array(legacyHeader.length - 1).fill(''), report.commentId, '', 'Leer', '']);
  return rows.map(row => row.map(csvField).join(';')).join('\r\n') + '\r\n';
}

// Only accept the quoted, semicolon-separated format written above. Definitions
// and comments can both contain line breaks, semicolons and doubled quotes.
function parseCommentCsv(csv) {
  const field = /"((?:[^"]|"")*)"(;|\r?\n|$)/y;
  const rows = [];
  let row = [];
  field.lastIndex = csv.startsWith('\uFEFF') ? 1 : 0;
  while (field.lastIndex < csv.length) {
    const match = field.exec(csv);
    if (!match) throw new Error('Die Datei ist keine gültige Kommentar-CSV.');
    const value = match[1].replaceAll('""', '"');
    row.push(value.startsWith("'") && csvGuard.test(value) ? value.slice(1) : value);
    if (match[2] !== ';') {
      if (rows.length && row.length !== rows[0].length) throw new Error('Eine Zeile der CSV ist unvollständig.');
      rows.push(row);
      row = [];
    }
  }
  if (row.length || rows.length < 2) throw new Error('Die Kommentar-CSV ist unvollständig.');
  return rows;
}

function standardCommentCell(view, column, row = '', values) {
  const selection = view.selection;
  if (row === '') {
    const value = column === 'Characteristic' ? 'Excel-Zeile / ' + column : column;
    return {selection, type: 'Spaltenkopf', row, column, value};
  }
  const col = view.headers.indexOf(column);
  const heading = !col && values[0] && values.slice(1).every(value => !value);
  return {selection, type: heading ? 'Abschnitt' : 'Datenzelle', row, column, section: Boolean(heading),
    value: heading ? values[0] : formatCell(values[col], column)};
}

// Store only coordinates, initials and user input in the tab. Rebuild cell
// metadata from the current HTML for both tab recovery and CSV imports.
function compactEntry({target, reviewer, kind, text}) {
  const selection = fields.map(([field]) => target.selection[field] ?? '');
  const cell = target.review ? {sheet: target.review.sheet, address: target.review.address}
    : {row: target.row, column: target.column};
  return {...cell, selection, reviewer, kind, text};
}

async function resolveEntries(records) {
  const cells = report.review ? await reviewCommentCells(records) : null;
  const bySelection = new Map(views.map(view =>
    [JSON.stringify(fields.map(([field]) => view.selection[field] ?? '')), view]));
  let previous, values;
  const entries = [];
  for (const [index, record] of records.entries()) {
    const {selection, reviewer, kind, text, metadata} = record;
    const view = bySelection.get(JSON.stringify(selection));
    let target;
    if (cells) {
      const cell = cells.get(record.sheet + '!' + record.address);
      if (cell) {
        const local = cell.review.scope === 'local' && !cell.review.notes;
        if (local ? view : !selection.some(Boolean)) target = {...cell, selection: local ? view.selection : {}};
      }
    } else if (view) {
      if (view !== previous) values = await decodeRows(view);
      previous = view;
      const {row, column} = record;
      const data = values[row - 5];
      if (view.headers.includes(column) && (row === '' || data?.some(Boolean))) {
        target = standardCommentCell(view, column, row, data);
      }
    }
    if (!target || (metadata && commentFields(target).some((value, i) => String(value) !== metadata[i]))) {
      throw new Error('Eintrag ' + (index + 1) + ' passt nicht zu dieser HTML-Datei.');
    }
    entries.push({target, reviewer, kind, text});
  }
  return entries;
}

function indexEntries(entries) {
  const loaded = new Map();
  for (const entry of entries) {
    const {target, reviewer, kind, text} = entry;
    if (
      !reviewer.trim() || reviewer !== reviewer.trim() || reviewer.length > 24 ||
      !(kind === 'Kommentar' && text.trim() || kind === 'Geprüft' && target.section && !text)
    ) {
      throw new Error('Kürzel, Kommentar oder Prüfmarkierung ist ungültig.');
    }
    const key = recordKey(target, reviewer, kind);
    if (loaded.has(key)) throw new Error('Doppelter Eintrag für dieselbe Zelle und dasselbe Kürzel.');
    loaded.set(key, entry);
  }
  return loaded;
}

async function readComments(csv, confirmLegacy) {
  const [header, ...rows] = parseCommentCsv(csv);
  const matches = expected => header.length === expected.length && header.every((name, i) => name === expected[i]);
  const legacy = matches(legacyHeader);
  if (!legacy && !matches(commentHeader)) throw new Error('Die Spalten passen nicht zu dieser Ansicht.');
  const legacyReviewer = legacy && confirmLegacy?.();
  if (legacy && !legacyReviewer) throw new Error('Die Ausleitung ist für diese CSV nicht bestätigt.');
  if (!legacy && rows.some(row => row.at(-4) !== report.commentId)) {
    throw new Error('Die CSV gehört zu einer anderen Ausleitung. Bitte die zugehörige HTML-Datei öffnen.');
  }
  if (!legacy && rows.length === 1 && rows[0].at(-2) === 'Leer') {
    const empty = rows[0].every((value, i) => !value || i === header.length - 4 || i === header.length - 2);
    if (!empty) throw new Error('Der leere Prüfstand enthält unerwartete Angaben.');
    return new Map();
  }
  const start = header.indexOf(selectionHeaders[0]);
  const records = rows.map(row => {
    const metadata = row.slice(0, legacyHeader.length - 1);
    const selection = row.slice(start, start + fields.length);
    const cell = report.review ? {sheet: row[1], address: row[2]}
      : {row: metadata.at(-3) === '' ? '' : Number(metadata.at(-3)), column: metadata.at(-2)};
    return {...cell, metadata, selection, reviewer: legacy ? legacyReviewer : row.at(-3),
      kind: legacy ? 'Kommentar' : row.at(-2), text: row.at(-1)};
  });
  return indexEntries(await resolveEntries(records));
}

async function mergeComments(current, incoming, choose) {
  const merged = new Map(current);
  for (const [key, next] of incoming) {
    const existing = merged.get(key);
    if (existing && existing.text !== next.text) {
      const decision = await choose(existing, next);
      if (decision === 'keep') continue;
      if (decision !== 'replace') return null;
    }
    merged.set(key, next);
  }
  return merged;
}
)---"

cohortCommentsScript <- r"---(
let comments = new Map();
let savedComments = new Map();
let pendingDownload;
const reviewerInput = document.querySelector('#reviewer');
const confirmDownload = document.querySelector('#confirm-download');
const tabNotice = document.querySelector('#tab-notice');
const tabKey = 'cohort-review:' + report.commentId;
const byCell = new Map();
const commentTargets = new WeakMap();
const commentMenu = document.querySelector('#comment-menu');
const commentEditor = document.querySelector('#comment-editor');
const commentOverview = document.querySelector('#comment-overview');
const commentInput = document.querySelector('#comment-text');
const openOverview = document.querySelector('#open-comment-overview');
const commentFile = document.querySelector('#comment-file');
const commentStatus = document.querySelector('#comment-status');
let menuCell;
let editedTarget;
let editedCell;

function reviewer() {
  return reviewerInput.value.trim();
}

function requireReviewer() {
  reviewerInput.setCustomValidity(reviewer() ? '' : 'Bitte zuerst dein Kürzel eintragen.');
  return reviewerInput.reportValidity();
}

function indexCells() {
  byCell.clear();
  for (const entry of comments.values()) {
    const key = commentKey(entry.target);
    if (!byCell.has(key)) byCell.set(key, []);
    byCell.get(key).push(entry);
  }
}

function refreshComments() {
  indexCells();
  for (const cell of viewport.querySelectorAll('th, td')) {
    const target = commentTargets.get(cell);
    if (target && (target.section || cell.classList.contains('has-comment') || byCell.has(commentKey(target)))) {
      markComment(cell, target);
    }
  }
  updateProgress();
  updateCommentWarning();
}

function updateProgress() {
  const buttons = viewport.querySelectorAll('.section-check');
  const checked = viewport.querySelectorAll('.section-check[aria-pressed=true]');
  document.querySelector('#section-progress').textContent = buttons.length && reviewer()
    ? checked.length + '/' + buttons.length + ' geprüft' : '';
}

function toggleSection(target) {
  if (!requireReviewer() || !commentEditor.hidden) return;
  const key = recordKey(target, reviewer(), 'Geprüft');
  if (comments.has(key)) comments.delete(key);
  else comments.set(key, {target, reviewer: reviewer(), kind: 'Geprüft', text: ''});
  refreshComments();
}

function markComment(cell, target) {
  const entries = byCell.get(commentKey(target)) ?? [];
  const notes = entries.filter(entry => entry.kind === 'Kommentar');
  cell.classList.toggle('has-comment', notes.length > 0);
  cell.querySelector('.comment-marker')?.remove();
  if (notes.length) {
    const marker = document.createElement('span');
    marker.className = 'comment-marker';
    marker.textContent = notes.length === 1 ? '◆' : '◆' + notes.length;
    marker.setAttribute('aria-label', 'Kommentiert von ' + notes.map(e => e.reviewer).join(', '));
    cell.append(marker);
  }
  if (target.section) {
    let button = cell.querySelector('.section-check');
    if (!button) {
      button = document.createElement('button');
      button.className = 'section-check';
      button.type = 'button';
      button.addEventListener('click', event => {
        event.stopPropagation();
        toggleSection(target);
      });
      cell.prepend(button);
    }
    const checked = entries.filter(entry => entry.kind === 'Geprüft').map(entry => entry.reviewer);
    const active = checked.includes(reviewer());
    button.textContent = active ? '✓' : '○';
    button.setAttribute('aria-pressed', active);
    const label = target.review?.notes ? 'Hinweis' : 'Abschnitt';
    button.title = (active ? 'Prüfmarkierung entfernen' : label + ' als geprüft markieren') +
      (checked.length ? ' · Geprüft von ' + checked.join(', ') : '');
    button.setAttribute('aria-label', button.title + ' · ' + commentCellLocation(target));
  }
}

function commentable(cell, target) {
  cell.tabIndex = 0;
  cell.setAttribute('aria-haspopup', 'true');
  commentTargets.set(cell, target);
  markComment(cell, target);
}

function closeCommentMenu() {
  commentMenu.hidden = true;
  menuCell = undefined;
}

function openCommentMenu(event, cell) {
  if (!commentTargets.has(cell) || event.target.closest('.section-check')) return;
  event.preventDefault();
  if (!commentEditor.hidden) {
    commentInput.focus({preventScroll: true});
    return;
  }
  hideTooltip();
  menuCell = cell;
  const target = commentTargets.get(cell);
  commentMenu.textContent = comments.has(recordKey(target, reviewer(), 'Kommentar')) ? 'Kommentar bearbeiten …' : 'Kommentar hinzufügen …';
  const position = cell.getBoundingClientRect();
  const x = event.clientX || position.left;
  const y = event.clientY || position.bottom;
  commentMenu.hidden = false;
  commentMenu.style.left = Math.max(4, Math.min(x, innerWidth - commentMenu.offsetWidth - 4)) + 'px';
  commentMenu.style.top = Math.max(4, Math.min(y, innerHeight - commentMenu.offsetHeight - 4)) + 'px';
  commentMenu.focus({preventScroll: true});
}

function commentSelection({site, source, ward, phase, fas}) {
  return [site, sourceNames[source] ?? source, ward, phase, fas].filter(Boolean).join(' · ');
}

function commentCellLocation(target) {
  if (target.review) return [target.review.sheet, target.review.address, target.column].join(' · ');
  return target.row === '' ? target.column : 'Excel-Zeile ' + target.row + ' · ' + target.column;
}

function commentLocation(target) {
  return [commentSelection(target.selection), target.type, commentCellLocation(target)].join(' · ');
}

function commentCellValue(target) {
  if (target.review) return target.review.label;
  return 'Zellwert: ' + (target.value || 'leer');
}

function editComment(cell) {
  if (!requireReviewer()) return;
  editedTarget = commentTargets.get(cell);
  reviewerInput.disabled = true;
  const existing = comments.get(recordKey(editedTarget, reviewer(), 'Kommentar'));
  document.querySelector('#comment-editor-title').textContent = 'Zellkommentar · ' + reviewer();
  const others = (byCell.get(commentKey(editedTarget)) ?? []).filter(e =>
    e.kind === 'Kommentar' && e.reviewer !== reviewer());
  document.querySelector('#other-comments').textContent = others.map(e => e.reviewer + ' · ' + e.text).join('\n');
  document.querySelector('#comment-selection').textContent = commentSelection(editedTarget.selection);
  document.querySelector('#comment-location').textContent = commentCellLocation(editedTarget);
  document.querySelector('#comment-value').textContent = commentCellValue(editedTarget);
  if (editedTarget.review) {
    hideTooltip();
    const details = document.createElement('details');
    details.appendChild(document.createElement('summary')).textContent = 'Definitionen anzeigen';
    details.appendChild(document.createElement('span')).textContent = reviewCaption(editedTarget.review);
    document.querySelector('#comment-value').append(details);
  }
  commentInput.value = existing?.text ?? '';
  commentInput.setCustomValidity('');
  document.querySelector('#delete-comment').hidden = !existing;
  editedCell = cell;
  commentEditor.hidden = false;
  positionCommentEditor();
  commentInput.focus({preventScroll: true});
}

function positionCommentEditor() {
  if (commentEditor.hidden) return;
  const gap = 8;
  const width = document.documentElement.clientWidth;
  const height = document.documentElement.clientHeight;
  const maxLeft = Math.max(gap, width - commentEditor.offsetWidth - gap);
  const maxTop = Math.max(gap, height - commentEditor.offsetHeight - gap);
  const anchor = editedCell.isConnected ? editedCell : openOverview;
  const cell = anchor.getBoundingClientRect();
  const table = viewport.getBoundingClientRect();
  const x = Math.max(table.left, cell.left);
  const y = Math.max(table.top, Math.min(cell.bottom, table.bottom));
  const above = Math.min(cell.top, table.bottom) - commentEditor.offsetHeight - gap;
  const top = y + gap <= maxTop || above < gap ? y + gap : above;
  commentEditor.style.left = Math.max(gap, Math.min(x, maxLeft)) + 'px';
  commentEditor.style.top = Math.max(gap, Math.min(top, maxTop)) + 'px';
}

function closeCommentEditor() {
  commentEditor.hidden = true;
  reviewerInput.disabled = false;
  (editedCell.isConnected ? editedCell : openOverview).focus({preventScroll: true});
  editedCell = undefined;
  editedTarget = undefined;
  updateCommentWarning();
}

function warnBeforeLeaving(event) {
  event.preventDefault();
  event.returnValue = true;
}

function updateCommentWarning() {
  const draft = editedTarget && commentInput.value !==
    (comments.get(recordKey(editedTarget, reviewer(), 'Kommentar'))?.text ?? '');
  const changed = !savedComments || comments.size !== savedComments.size ||
    [...comments].some(([key, entry]) => savedComments.get(key)?.text !== entry.text);
  if (draft || changed) window.addEventListener('beforeunload', warnBeforeLeaving);
  else window.removeEventListener('beforeunload', warnBeforeLeaving);
  const count = [...comments.values()].filter(entry => entry.kind === 'Kommentar').length;
  openOverview.textContent = 'Kommentare prüfen (' + count + ')' + (changed || draft ? ' · ungesichert' : '');
  document.querySelector('#download-comments').disabled = !comments.size && !changed;
  confirmDownload.hidden = !pendingDownload;
  try {
    const selection = Object.fromEntries(fields.map(([field], i) => [field, controls[i].value]));
    const state = {
      reviewer: reviewer(), changed, entries: Array.from(comments.values(), compactEntry),
      selection, left: viewport.scrollLeft, top: viewport.scrollTop
    };
    if (report.review) state.review = {scope: reviewScope, notes: reviewNotes, filter: changeFilter.value};
    if (draft) state.draft = compactEntry({target: editedTarget, reviewer: reviewer(), kind: 'Kommentar', text: commentInput.value});
    sessionStorage.setItem(tabKey, JSON.stringify(state));
  } catch {
    tabNotice.textContent = 'Der Tab kann den Stand nicht zwischenspeichern. Vor dem Neuladen die CSV sichern.';
  }
}

async function openReport() {
  let state, draft;
  try {
    state = JSON.parse(sessionStorage.getItem(tabKey));
    if (state) {
      const entries = await resolveEntries(state.draft ? [...state.entries, state.draft] : state.entries);
      if (state.draft) draft = entries.pop();
      comments = indexEntries(entries);
      reviewerInput.value = state.reviewer;
      savedComments = state.changed ? null : new Map(comments);
      indexCells();
      if (state.review && report.review && ['local', 'global'].includes(state.review.scope)) {
        reviewScope = state.review.scope;
        reviewNotes = state.review.notes;
        changeFilter.value = state.review.filter;
      }
    }
  } catch {
    state = draft = null;
    tabNotice.textContent = 'Zwischenspeicher nicht verfügbar. Bitte lade die letzte CSV und sichere Änderungen vor dem Neuladen.';
  }
  await render(0, state?.selection);
  if (state) {
    viewport.scrollTo(state.left, state.top);
    if (draft) {
      await goToComment(draft.target);
      commentInput.value = draft.text;
    }
    updateCommentWarning();
  }
  // Capture navigation since the last edit, including filters and scrolling.
  window.addEventListener('pagehide', updateCommentWarning);
}

function storeComment(text) {
  const target = editedTarget;
  const key = recordKey(target, reviewer(), 'Kommentar');
  if (text === null) comments.delete(key);
  else comments.set(key, {target, text, reviewer: reviewer(), kind: 'Kommentar'});
  closeCommentEditor();
  refreshComments();
}

function downloadComments() {
  const csv = commentCsv(comments);
  const url = URL.createObjectURL(new Blob(['\uFEFF', csv], {type: 'text/csv;charset=utf-8'}));
  const link = document.createElement('a');
  link.href = url;
  const filename = decodeURIComponent(window.location.pathname.split('/').pop()).replace(/\.html?$/i, '');
  const now = new Date();
  const stamp = new Date(now.getTime() - now.getTimezoneOffset() * 60000).toISOString()
    .slice(0, 19).replace('T', '_').replaceAll(':', '-');
  link.download = filename + '_comments_' + stamp + '.csv';
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  // A browser download can still be cancelled or blocked after the click.
  pendingDownload = new Map(comments);
  confirmDownload.hidden = false;
  commentStatus.textContent = 'Prüfe, ob ' + link.download + ' gespeichert wurde. Bestätige erst danach.';
}

function resolveConflict(existing, incoming) {
  const dialog = document.querySelector('#comment-conflict');
  dialog.querySelector('p').textContent = existing.reviewer + ' · ' + commentLocation(existing.target);
  dialog.querySelector('#existing-text').textContent = existing.text;
  dialog.querySelector('#incoming-text').textContent = incoming.text;
  dialog.returnValue = 'cancel';
  return new Promise(resolve => {
    dialog.addEventListener('close', () => resolve(dialog.returnValue), {once: true});
    dialog.showModal();
  });
}

async function loadComments(files, merge) {
  const actions = commentOverview.querySelectorAll('.comment-actions button');
  actions.forEach(button => button.disabled = true);
  commentStatus.textContent = 'Kommentare werden geprüft …';
  try {
    let loaded = merge ? new Map(comments) : null;
    let legacy = false;
    for (const file of files) {
      const csv = await file.text();
      if (!commentOverview.open) return;
      const imported = await readComments(csv, () => {
        legacy = true;
        return window.prompt(file.name + ' enthält keine Ausleitungskennung. Nur fortfahren, wenn du die Herkunft geprüft hast. Bitte das Kürzel der prüfenden Person eingeben.')?.trim();
      });
      if (!commentOverview.open) return;
      loaded = merge ? await mergeComments(loaded, imported, resolveConflict) : imported;
      if (!loaded) throw new Error('Zusammenführen abgebrochen.');
    }
    if (
      !merge && (comments.size || !savedComments || savedComments.size) &&
      !window.confirm('Alle aktuellen Kommentare und Prüfmarkierungen durch den Stand aus der CSV ersetzen?')
    ) {
      commentStatus.textContent = 'Der aktuelle Stand bleibt erhalten.';
      return;
    }
    comments = loaded;
    pendingDownload = undefined;
    if (!merge) savedComments = legacy ? null : new Map(comments);
    refreshComments();
    showCommentOverview();
    commentStatus.textContent = merge ? 'Prüfstände zusammengeführt.' : 'Prüfstand geladen.';
  } catch (error) {
    commentStatus.textContent = 'Stand unverändert. ' + error.message;
  } finally {
    actions.forEach(button => button.disabled = false);
    updateCommentWarning();
  }
}

async function goToComment(target, edit = true) {
  commentOverview.close();
  if (report.review) await revealReviewComment(target);
  else if (!fields.every(([field], index) => controls[index].value === target.selection[field])) {
    await render(0, target.selection);
  }
  const key = commentKey(target);
  const cell = Array.from(viewport.querySelectorAll('th, td')).find(element => {
    const location = commentTargets.get(element);
    return location && commentKey(location) === key;
  });
  if (cell) {
    cell.scrollIntoView({block: 'center', inline: 'nearest'});
    if (edit) editComment(cell);
    else cell.focus({preventScroll: true});
  }
}

function showCommentOverview() {
  if (!commentEditor.hidden) {
    commentInput.focus({preventScroll: true});
    return;
  }
  const list = document.querySelector('#comment-list');
  const sections = document.querySelector('#checked-list');
  list.replaceChildren();
  sections.replaceChildren();
  let checked = 0;
  let differences = 0;
  for (const entries of byCell.values()) {
    const notes = entries.filter(entry => entry.kind === 'Kommentar');
    const differing = new Set(notes.map(e => e.text)).size > 1;
    if (differing) differences++;
    for (const {target, reviewer: author, kind, text} of entries) {
      const section = kind === 'Geprüft';
      if (section) checked++;
      const item = document.createElement('li');
      const location = document.createElement('strong');
      const value = document.createElement('p');
      const message = document.createElement('p');
      const edit = document.createElement('button');
      location.textContent = author + ' · ' + commentLocation(target);
      value.textContent = commentCellValue(target);
      message.textContent = text;
      if (differing && !section) item.className = 'different-comments';
      edit.type = 'button';
      edit.className = 'comment-icon-button';
      const editable = !section && reviewer() === author;
      edit.textContent = editable ? '✎' : '↗';
      edit.title = editable ? 'Kommentar bearbeiten' : 'Zur Zelle';
      edit.setAttribute('aria-label', edit.title + ' · ' + location.textContent);
      edit.addEventListener('click', () => goToComment(target, editable));
      item.append(location, edit, value, message);
      (section ? sections : list).append(item);
    }
  }
  sections.parentElement.hidden = !checked;
  sections.previousElementSibling.textContent = 'Prüfmarkierungen (' + checked + ')';
  document.querySelector('#comment-summary').textContent =
    'Kommentare (' + (comments.size - checked) + ') · Prüfmarkierungen (' + checked + ')' +
    (differences ? ' · Unterschiedliche Kommentare zu ' + differences + ' Zelle(n) sind farbig markiert.' : '');
  commentStatus.textContent = pendingDownload ? 'Bitte prüfe und bestätige den letzten Download.' : '';
  updateCommentWarning();
  if (!commentOverview.open) commentOverview.showModal();
}

viewport.addEventListener('contextmenu', event => openCommentMenu(event, event.target.closest('th, td')));
viewport.addEventListener('click', event => {
  if (!window.getSelection()?.toString()) openCommentMenu(event, event.target.closest('th, td'));
});
viewport.addEventListener('keydown', event => {
  if (event.target.closest('.section-check')) return;
  if (['Enter', ' ', 'ContextMenu'].includes(event.key) || (event.shiftKey && event.key === 'F10')) {
    openCommentMenu(event, event.target.closest('th, td'));
  }
});
viewport.addEventListener('scroll', closeCommentMenu, {passive: true});
window.addEventListener('resize', closeCommentMenu);
window.addEventListener('scroll', positionCommentEditor, {capture: true, passive: true});
window.addEventListener('resize', positionCommentEditor);
new ResizeObserver(positionCommentEditor).observe(commentEditor);
document.addEventListener('pointerdown', event => {
  if (event.target !== commentMenu) closeCommentMenu();
});
// Safari can move focus away from a button before dispatching its click.
document.addEventListener('focusin', event => {
  if (event.target !== commentMenu && event.target !== menuCell) closeCommentMenu();
});
commentMenu.addEventListener('keydown', event => {
  if (event.key === 'Escape') {
    const cell = menuCell;
    closeCommentMenu();
    cell?.focus({preventScroll: true});
  }
});
commentMenu.addEventListener('click', () => {
  const cell = menuCell;
  closeCommentMenu();
  if (cell) editComment(cell);
});
document.querySelector('#comment-editor form').addEventListener('submit', event => {
  event.preventDefault();
  if (!commentInput.value.trim()) {
    commentInput.setCustomValidity('Bitte einen Kommentar eingeben.');
    commentInput.reportValidity();
    return;
  }
  storeComment(commentInput.value);
});
commentInput.addEventListener('input', () => {
  commentInput.setCustomValidity('');
  updateCommentWarning();
});
document.querySelector('#delete-comment').addEventListener('click', () => storeComment(null));
document.querySelector('#cancel-comment').addEventListener('click', closeCommentEditor);
commentEditor.addEventListener('keydown', event => {
  if (event.key === 'Escape') closeCommentEditor();
});
openOverview.addEventListener('click', showCommentOverview);
document.querySelector('#close-comment-overview').addEventListener('click', () => commentOverview.close());
document.querySelector('#download-comments').addEventListener('click', downloadComments);
confirmDownload.addEventListener('click', () => {
  savedComments = pendingDownload;
  pendingDownload = undefined;
  updateCommentWarning();
  commentStatus.textContent = 'Download bestätigt.';
});
reviewerInput.addEventListener('input', () => reviewerInput.setCustomValidity(''));
reviewerInput.addEventListener('change', refreshComments);
document.querySelector('#load-comments').addEventListener('click', () => {
  commentFile.multiple = false;
  commentFile.click();
});
document.querySelector('#merge-comments').addEventListener('click', () => {
  commentFile.multiple = true;
  commentFile.click();
});
commentFile.addEventListener('change', () => {
  const files = Array.from(commentFile.files);
  commentFile.value = '';
  if (files.length) loadComments(files, commentFile.multiple);
});
)---"

# Keep the template in the script so it can be copied as a single file.
cohortHTMLTemplate <- c(
  "<!doctype html>",
  "<html lang=\"de\">",
  "<meta charset=\"utf-8\">",
  "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">",
  "<title>Kohortenbeschreibung</title>",
  "<style>",
  "*{box-sizing:border-box}body{margin:0;background:#f3f6f7;color:#142d34;font:16px system-ui}",
  "main{display:flex;flex-direction:column;height:100dvh;margin:0 auto;padding:clamp(8px,1vw,16px)}",
  ".results{display:flex;flex:1;flex-direction:column;min-height:0}",
  "h1{font-size:clamp(1.2rem,2vw,1.7rem);margin:.2em 0}",
  "h2{font-size:1.15rem;margin:0}",
  "section{min-width:0;background:white;border:1px solid #d5e0e2;border-radius:12px;padding:10px;margin-top:8px}",
  ".filters{display:grid;grid-template-columns:repeat(auto-fit,minmax(120px,1fr));gap:8px}",
  "select{margin-top:3px;display:block;width:100%;font:inherit;padding:5px;color:inherit}",
  ".integrity-warning{color:#762800;background:#fff2dc;border-left:4px solid #aa4b00;padding:6px 10px}",
  "#integrity-details{max-height:22vh;overflow:auto}",
  "p{color:#405961;margin:.5em 0}",
  "#status:empty{display:none}",
  ".table{flex:1;min-height:0;overflow:auto;border:1px solid #d5e0e2}",
  "table{width:100%;min-width:102rem;border-collapse:separate;border-spacing:0;table-layout:fixed;font-size:.875rem}",
  "th,td{text-align:right;padding:8px;border-bottom:1px solid #d5e0e2;overflow-wrap:anywhere}",
  "th{position:sticky;top:0;z-index:2;background:#e6eff1;vertical-align:bottom}",
  "th:first-child,td:first-child{position:sticky;left:0;width:clamp(9rem,27vw,24rem);text-align:left;border-right:1px solid #d5e0e2}",
  "th:first-child{z-index:3}",
  "td:first-child{z-index:1;background:#fff}",
  "tbody tr:nth-child(even) td:where(:not(.integrity-warning)){background:#f3f6f7}",
  "#tooltip .warning-reason{font-weight:600;color:#ffda93}",
  ".excel-row{display:inline-block;min-width:4ch;margin-right:.65rem;color:#405961;font-variant-numeric:tabular-nums}",
  "@media (max-height:560px){",
  "  main{height:auto;min-height:100dvh}",
  "  .table{flex:none;height:65dvh}",
  "}",
  "tbody .group-heading td,tbody .group-heading th{",
  "  background:#dcebed;border-top:2px solid #6b969e;border-bottom:1px solid #a9c5ca;",
  "  padding-top:11px;padding-bottom:11px",
  "}",
  "tbody .group-heading th{top:auto;z-index:1;text-align:left;color:#163f48}",
  "",
  ".has-tooltip{cursor:help;text-decoration:underline dotted;text-underline-offset:.2em}",
  ".has-tooltip:focus-visible{outline:2px solid #28616d;outline-offset:2px}",
  "#tooltip .tooltip-heading{display:block;font-weight:650}",
  "#tooltip > * + div{margin-top:5px;padding-top:5px;border-top:1px solid #a9c5ca}",
  "#tooltip{",
  "  position:fixed;z-index:5;max-width:min(36rem,calc(100vw - 24px));padding:8px 12px;",
  "  background:#163f48;color:white;border-radius:6px;overflow:auto;overscroll-behavior:contain;",
  "  font-size:.875rem;overflow-wrap:anywhere;white-space:pre-line",
  "}",
  "header{display:flex;align-items:center;gap:8px;flex-wrap:wrap}",
  "header h1{margin-right:auto}",
  "main:has(.results[hidden]) header :is(button,label,#section-progress){display:none}",
  "#report-details{width:min(68rem,95vw);max-height:90dvh}",
  "#report-details summary{cursor:pointer;padding:6px 0;font-weight:600}",
  "#exclusions div{overflow:auto} #exclusions table{table-layout:auto;min-width:0}",
  "#exclusions th{min-width:8rem;text-align:right} #exclusions tbody th{top:auto}",
  "#exclusions th:first-child{text-align:left;min-width:14rem;width:22rem}",
  ".results{padding:0;overflow:hidden}",
  ".results .table{border:0}",
  ".comment-actions{display:flex;gap:8px;flex-wrap:wrap;margin-top:12px}",
  ".comment-button,#comment-menu,.comment-dialog button{font:inherit;color:inherit;padding:6px 10px}",
  "#comment-menu{position:fixed;z-index:6;background:white;border:1px solid #6b969e;border-radius:6px;box-shadow:0 3px 12px #163f4840}",
  "[aria-haspopup]:focus-visible{outline:2px solid #28616d;outline-offset:-2px}",
  ".comment-marker{color:#006173;font-size:.8em;margin-inline-start:.35em}",
  "#reviewer{font:inherit;width:8ch;padding:5px;border:1px solid #639398;border-radius:4px}",
  "#section-progress{font-size:.875rem;color:#20555d}",
  ".section-check{float:right;cursor:pointer;border:1px solid #639398;border-radius:4px;",
  "  width:1.75rem;height:1.75rem;margin-left:4px;background:white;color:#163f48;font:inherit}",
  ".section-check[aria-pressed=true],#confirm-download{background:#20555d;color:white}",
  "#tab-notice:empty,#other-comments:empty,#comment-status:empty{display:none}",
  "#tab-notice,.different-comments{background:#fff2dc;color:#762800;padding:6px}",
  "#other-comments,#comment-conflict pre{white-space:pre-wrap;overflow-wrap:anywhere;max-height:24vh;overflow:auto}",
  "#comment-conflict{width:min(36rem,96vw)}",
  ".comment-dialog{color:#142d34;background:white;border:1px solid #a9c5ca;border-radius:10px;padding:20px;overflow:auto;overflow-wrap:anywhere}",
  ".comment-dialog::backdrop{background:#142d3440}",
  "#comment-editor{position:fixed;z-index:6;width:min(27rem,calc(100% - 16px));max-height:calc(100% - 16px);",
  "  box-shadow:0 6px 24px #163f4833}",
  "#comment-text{display:block;width:100%;min-height:6rem;margin-top:6px;font:inherit;resize:vertical}",
  "#comment-overview{width:min(44rem,calc(100% - 24px));max-height:calc(100dvh - 24px)}",
  ".comment-overview-heading{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}",
  ".comment-dialog .comment-icon-button{display:grid;place-items:center;min-width:36px;min-height:36px;",
  "  font-size:1.35rem;line-height:1;padding:0;border:1px solid transparent;border-radius:6px;background:transparent}",
  ".comment-dialog .comment-icon-button:hover{background:#e6eff1;border-color:#a9c5ca}",
  "#comment-overview ul{list-style:none;padding:0;margin:0}",
  "#comment-overview li{display:grid;grid-template-columns:minmax(0,1fr) auto;align-items:center;",
  "  column-gap:12px;border-top:1px solid #d5e0e2;padding:12px 0}",
  "#comment-overview li p{grid-column:1 / -1;white-space:pre-wrap;margin:0}",
  "#plausibility{max-height:28vh;overflow:auto}",
  ".site-grid{display:flex;gap:12px;overflow:auto;padding:8px 0}",
  ".site-grid article{min-width:275px;flex:1;background:#f3f7fa;padding:12px;border-radius:6px}",
  ".site-grid select{display:block;width:100%;margin:8px 0}",
  ".site-grid dl{display:grid;grid-template-columns:1fr auto;gap:6px;font-variant-numeric:tabular-nums}",
  ".site-grid dd{margin:0;text-align:right;font-weight:600}",
  "#comparison{margin:8px 0;max-height:42vh;overflow:auto}",
  "#cohort-tabs,#cohort-summary form,#cohort-summary .paging{display:flex;flex-wrap:wrap;gap:8px;margin:6px 0}",
  "#cohort-tabs:empty{display:none}",
  "#cohort-tabs button,#cohort-summary button,#cohort-summary input{font:inherit;padding:6px 12px;border:1px solid #639398;border-radius:6px;background:white}",
  "#cohort-tabs button[aria-pressed=true]{background:#20555d;color:white}",
  "#cohort-tabs button,#cohort-summary button:enabled{cursor:pointer}",
  "#cohort-summary{display:flex;flex:1;flex-direction:column;min-height:0}",
  "#cohort-summary label{flex:1;min-width:9rem}",
  "#cohort-summary output{margin:6px 0}",
  "#cohort-summary table{table-layout:auto;min-width:100%;width:max-content}",
  "#cohort-summary :is(th,td){min-width:7rem;max-width:23rem;white-space:normal}",
  "#cohort-summary :is(th,td):first-child{min-width:13rem;max-width:28vw}",
  "#cohort-summary[hidden],#cohort-summary .paging[hidden],.results[hidden],.filters[hidden]{display:none}",
  "@media(max-width:720px),(max-height:680px){main{height:auto;min-height:100dvh}#cohort-summary .table{flex:none;height:65dvh}}",
  "</style>",
  "<main><header><h1>Kohortenbeschreibung</h1>",
  "  <label for='reviewer'>Kürzel <input id='reviewer' maxlength='24' required autocomplete='off'></label>",
  "  <span id='section-progress' title='Eigene Prüfmarkierungen in der sichtbaren Auswahl'></span>",
  "  <button type='button' class='comment-button' id='open-details' aria-haspopup='dialog'>Details</button>",
  "  <button type='button' class='comment-button' id='open-comment-overview'>Kommentare prüfen (0)</button>",
  "</header>",
  "<p id='tab-notice' role='status'></p>",
  "<nav id='cohort-tabs' aria-label='Kohortenansichten'></nav>",
  "<section class='filters' aria-label='Auswahl'></section>",
  "<section class='results'>",
  "  <p id='status' role='status'></p>",
  "  <div class='table' tabindex='0' role='region' aria-label='Kohortentabelle'>",
  "    <table><thead></thead><tbody></tbody></table>",
  "  </div>",
  "</section>",
  "<section id='cohort-summary' hidden>",
  "  <p></p><form></form>",
  "  <div class='paging'><input type='search' aria-label='Tabelle durchsuchen' placeholder='Tabelle durchsuchen'>",
  "  <button class='back'>Zurück</button><button class='next'>Weiter</button></div>",
  "  <output aria-live='polite'></output><div class='table' tabindex='0'></div>",
  "</section>",
  "</main>",
  "<dialog id='report-details' class='comment-dialog' aria-labelledby='selection'>",
  "  <div class='comment-overview-heading'><h2 id='selection'>Ergebnisse</h2>",
  "    <form method='dialog'><button class='comment-icon-button' aria-label='Schließen'>×</button></form></div>",
  "  <details id='comparison' hidden><summary>Lieferungen und Standortvergleich</summary>",
  "    <ul></ul><label>Excel-Zeile <select></select></label><div class='site-grid'></div></details>",
  "  <details id='exclusions' hidden><summary>Fallauswahl und Ausschlüsse</summary>",
  "    <p>Alle Stationen der gewählten Datenquelle vor FAS 1. Bei einer Überschneidung entfallen alle Fälle der Person.</p>",
  "    <div><table></table></div></details>",
  "  <details id='plausibility'><summary></summary><ul></ul>",
  "    <p>Vergleiche nur auswertbare Angaben. Prüfe fehlende Werte und Wertebereiche standortübergreifend.",
  "    ATC-Codeebenen und gleiche Stations- und Krankenhausdauer bitte fachlich beurteilen.</p></details>",
  "  <details id=\"integrity-details\" hidden><summary></summary><ul></ul></details>",
  "  <p id=\"file-integrity\" hidden></p>",
  "  <p id='run'></p><p id='period'></p><p id='ward'></p>",
  "  <p>Gib dein Kürzel ein. Mit dem Kreis markierst du einen Abschnitt als geprüft.",
  "  Per Klick oder Rechtsklick auf eine Zelle kannst du einen Kommentar hinzufügen.",
  "  Unter <strong>Kommentare prüfen</strong> kannst du alle Kommentare als CSV herunterladen",
  "  und die Prüfung später mit <strong>Kommentare laden</strong> fortsetzen.",
  "  Lade die geprüfte CSV anschließend in die Nextcloud hoch.</p>",
  "</dialog>",
  "<button type=\"button\" id=\"comment-menu\" hidden></button>",
  "<div id=\"comment-editor\" class=\"comment-dialog\" role=\"dialog\" aria-labelledby=\"comment-editor-title\" hidden>",
  "  <h2 id=\"comment-editor-title\">Zellkommentar</h2>",
  "  <p><span id=\"comment-selection\"></span><br><span id=\"comment-location\"></span></p>",
  "  <p id=\"comment-value\"></p>",
  "  <p id='other-comments'></p>",
  "  <form>",
  "    <textarea id=\"comment-text\" aria-label=\"Kommentar\" required></textarea>",
  "    <div class=\"comment-actions\">",
  "      <button type=\"submit\">Kommentar übernehmen</button>",
  "      <button type=\"button\" id=\"delete-comment\">Löschen</button>",
  "      <button type=\"button\" id=\"cancel-comment\">Abbrechen</button>",
  "    </div>",
  "  </form>",
  "</div>",
  "<dialog id=\"comment-overview\" class=\"comment-dialog\" aria-labelledby=\"comment-overview-title\">",
  "  <div class=\"comment-overview-heading\">",
  "    <h2 id=\"comment-overview-title\">Kommentare und Prüfstand</h2>",
  "    <button type=\"button\" id=\"close-comment-overview\" class=\"comment-icon-button\"",
  "      aria-label=\"Übersicht schließen\" title=\"Übersicht schließen\" autofocus>×</button>",
  "  </div>",
  "  <p id=\"comment-summary\"></p>",
  "  <p>Prüfe die Kommentare und Zellwerte vor dem CSV-Download.</p>",
  "  <p>Sichere den Stand vor dem Schließen als CSV. Zum Fortsetzen lade die letzte CSV in dieselbe HTML-Datei.</p>",
  "  <div class=\"comment-actions\">",
  "    <button type=\"button\" id=\"download-comments\">Kommentare herunterladen</button>",
  "    <button type='button' id='confirm-download' hidden>CSV gespeichert</button>",
  "    <button type=\"button\" id=\"load-comments\">Kommentare laden</button>",
  "    <button type='button' id='merge-comments'>Zusammenführen</button>",
  "    <input type=\"file\" id=\"comment-file\" accept=\".csv,text/csv\" hidden>",
  "  </div>",
  "  <p id=\"comment-status\" role=\"status\"></p>",
  "  <details hidden><summary></summary><ul id='checked-list'></ul></details>",
  "  <ul id=\"comment-list\"></ul>",
  "</dialog>",
  "<dialog id='comment-conflict' class='comment-dialog' aria-labelledby='conflict-title'>",
  "  <h2 id='conflict-title'>Zwei Kommentare mit demselben Kürzel</h2><p></p>",
  "  <strong>Bisheriger Kommentar</strong><pre id='existing-text'></pre>",
  "  <strong>Aus der CSV</strong><pre id='incoming-text'></pre>",
  "  <form method='dialog' class='comment-actions'>",
  "    <button value='keep'>Bisherigen behalten</button><button value='replace'>Aus CSV übernehmen</button>",
  "    <button value='cancel' autofocus>Abbrechen</button>",
  "  </form>",
  "</dialog>",
  "<div id=\"tooltip\" role=\"tooltip\" hidden></div>",
  "<script type=\"application/json\" id=\"cohort-data\">",
  "__COHORT_DATA__",
  "</script>",
  "<script>",
  "const report = JSON.parse(document.querySelector('#cohort-data').textContent);",
  "// comment-source",
  "const integrityDetails = document.querySelector(\"#integrity-details\");",
  "const verified = \"Prüfsumme stimmt überein\";",
  "const issues = Object.entries(report.checks).filter(([, state]) => state !== verified);",
  "if (issues.length) {",
  "  integrityDetails.hidden = false;",
  "  integrityDetails.classList.add(\"integrity-warning\");",
  "  integrityDetails.querySelector(\"summary\").textContent = \"Dateiprüfung · \" + issues.length + \" Auffälligkeit(en)\";",
  "  for (const [file, state] of issues) {",
  "    const item = document.createElement(\"li\");",
  "    item.textContent = file + \" — \" + state;",
  "    integrityDetails.querySelector(\"ul\").append(item);",
  "  }",
  "}",
  "const views = report.views;",
  "function formatDates(text) {",
  "  return text.replace(/\\b(\\d{4})-(\\d{2})-(\\d{2})\\b/g, (_, year, month, day) => `${day}.${month}.${year}`);",
  "}",
  "const runTime = report.run.match(/^(\\d{4}-\\d{2}-\\d{2})_(\\d{2})-(\\d{2})-(\\d{2})(Z)?(?:_|$)/);",
  "if (runTime) {",
  "  const [, day, hour, minute, second, utc] = runTime;",
  "  const time = new Date(`${day}T${hour}:${minute}:${second}${utc ?? ''}`);",
  "  document.querySelector('#run').textContent = 'Lauf vom ' +",
  "    new Intl.DateTimeFormat('de-DE', {day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit'}).format(time) + ' Uhr';",
  "}",
  "if (report.origin) {",
  "  const origin = document.createElement('p');",
  "  origin.textContent = 'Quelle: ' + report.origin.path;",
  "  document.querySelector('#run').after(origin);",
  "}",
  "const fields = [['source','Datenquelle'],['ward','Station'],['phase','Studie'],['fas','FAS']];",
  r"---(
const comparison = document.querySelector('#comparison');
const deliveries = report.deliveries ?? {};
function showExclusions(source) {
  const panel = document.querySelector('#exclusions');
  const sites = report.deliveries ? Object.entries(deliveries) : [['Standort', report]];
  const columns = sites.map(([site, entry]) => [site, entry.exclusions?.[source]]);
  panel.hidden = !columns.some(([,counts]) => counts);
  if (panel.hidden) return;
  const table = panel.querySelector('table');
  table.replaceChildren();
  const header = table.createTHead().insertRow();
  for (const label of [source === 'regular' ? 'Regulär' : 'Broad Consent', ...columns.map(([site]) => site)]) {
    header.appendChild(document.createElement('th')).textContent = label;
  }
  const body = table.createTBody();
  for (const [key,label] of Object.entries({
    patients_before_overlap_check:'Patienten vor Prüfung',
    cases_before_overlap_check:'Fälle vor Prüfung',
    overlap_excluded_patients:'Ausgeschlossene Patienten',
    overlap_direct_cases:'Direkt überlappende Fälle',
    overlap_additional_cases:'Zusätzlich ausgeschlossene Fälle',
    overlap_unassessable_cases:'Zeitlich nicht beurteilbare Fälle',
    overlap_excluded_fas1_cases:'Ausgeschlossene Fälle, die sonst in FAS 1 wären',
    overlap_additional_fas1_cases:'Davon zusätzlich ausgeschlossene Fälle'
  })) {
    const row = body.insertRow();
    row.appendChild(document.createElement('th')).textContent = label;
    for (const [,counts] of columns) row.insertCell().textContent = counts?.[key] ?? '–';
  }
}
if (report.deliveries) {
  comparison.hidden = false;
  fields.unshift(['site', 'Standort']);
  const inventory = comparison.querySelector('ul');
  for (const [site, entry] of Object.entries(deliveries)) {
    const item = document.createElement('li');
    item.textContent = [site, entry.path, entry.status, entry.zipExclusion].filter(Boolean).join(' · ');
    inventory.append(item);
  }
}
async function decodeRows(view) {
  const bytes = Uint8Array.from(atob(view.rows), byte => byte.charCodeAt(0));
  const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate'));
  return new Response(stream).json();
}
let selectedRow = 6;
function compareRows(view, rows, version) {
  if (!report.deliveries) return;
  const selector = comparison.querySelector('select');
  selector.replaceChildren();
  rows.forEach(([label, ...cells], i) => {
    if (cells.some(Boolean)) selector.add(new Option((i+5) + ' · ' + label, i+5));
  });
  if ([...selector.options].some(option => Number(option.value) === selectedRow)) selector.value = selectedRow;
  const grid = comparison.querySelector('.site-grid');
  function show() {
    selectedRow = Number(selector.value);
    grid.replaceChildren();
    for (const [site, entry] of Object.entries(deliveries)) {
      const card = document.createElement('article');
      const heading = document.createElement('strong');
      heading.textContent = site;
      card.append(heading);
      grid.append(card);
      const candidates = views.filter(candidate => candidate.selection.site === site &&
        ['source','phase','fas'].every(key => candidate.selection[key] === view.selection[key]));
      const ward = card.appendChild(document.createElement('select'));
      ward.setAttribute('aria-label', 'Station ' + site);
      candidates.forEach((v, i) => ward.add(new Option(v.selection.ward, i)));
      const index = candidates.findIndex(v => v.selection.ward === view.selection.ward);
      if (index >= 0) ward.selectedIndex = index;
      const panel = card.appendChild(document.createElement('div'));
      if (!candidates.length) {
        ward.hidden = true;
        panel.textContent = 'Kombination nicht geliefert · ' + entry.status;
        continue;
      }
      async function display() {
        const candidate = candidates[ward.selectedIndex];
        const data = candidate === view ? rows : await decodeRows(candidate);
        if (version !== selectionVersion || !card.isConnected || candidates[ward.selectedIndex] !== candidate) return;
        panel.replaceChildren();
        const text = line => { panel.appendChild(document.createElement('p')).textContent = line; };
        text(candidate.selection.period);
        text(candidate.selection.ward_description);
        text(candidate.selection.definition ?? 'Definition nicht dokumentiert');
        text(entry.checks[candidate.file] ?? 'Ohne Prüfsumme');
        const row = data[selectedRow-5];
        if (!row || row[0] !== rows[selectedRow-5]?.[0]) {
          text('Zeile fehlt oder weicht ab');
          return;
        }
        const rule = entry.rules?.rows?.[selectedRow-1];
        const active = deliveries[view.selection.site].rules;
        const activeRule = active?.rows?.[selectedRow-1];
        if (
          !rule || !activeRule || entry.rules.template !== active.template ||
          entry.rules.filters[selectedRow-1] !== active.filters[selectedRow-1] ||
          JSON.stringify(entry.rules.texts[rule]) !== JSON.stringify(active.texts[activeRule])
        ) {
          text('Definition abweichend oder unbestätigt');
        }
        const details = panel.appendChild(document.createElement('dl'));
        candidate.headers.slice(1).forEach((header, i) => {
          const value = row[i+1];
          if (!value && !['N','n','Missing Information'].includes(header)) return;
          details.appendChild(document.createElement('dt')).textContent = header;
          details.appendChild(document.createElement('dd')).textContent =
            value === 'NA' ? 'Nicht verfügbar' : !value ? 'Nicht ausgewiesen' : formatCell(value, header);
        });
        for (const finding of candidate.findings.filter(f => f.row === selectedRow)) text(finding.rule);
        const open = panel.appendChild(document.createElement('button'));
        open.textContent = 'Zur Tabellenzeile';
        open.onclick = async () => {
          detailsDialog.close();
          comparison.open = false;
          await render(0, candidate.selection);
          document.querySelector('[data-excel-row="' + selectedRow + '"]')?.scrollIntoView({block: 'center'});
        };
      }
      ward.onchange = display;
      display();
    }
  }
  selector.onchange = show;
  show();
}
)---",
  "const sourceNames = {regular: 'Regulär', broad_consent: 'Broad Consent'};",
  "const proportionFormat = new Intl.NumberFormat('de-DE', {",
  "  minimumFractionDigits: 2, maximumFractionDigits: 2",
  "});",
  "const statisticFormat = new Intl.NumberFormat('de-DE', {",
  "  minimumFractionDigits: 3, maximumFractionDigits: 3",
  "});",
  "const numericStatistics = new Set(['Median', 'Q1', 'Q3', 'Mean', 'SD', 'Minimum', 'Maximum']);",
  "const columnNotes = new Map([",
  "  ['Characteristic', 'Merkmal der Kohorte'],",
  "  ['Proportion (estimate)', 'Geschätzter Anteil unter den auswertbaren Fällen'],",
  "  ['Proportion (lower bound 95% CI)', 'Untere Grenze des 95-%-Konfidenzintervalls'],",
  "  ['Proportion (upper bound 95% CI)', 'Obere Grenze des 95-%-Konfidenzintervalls'],",
  "  ['Median', 'Median'],",
  "  ['Q1', 'Erstes Quartil (25. Perzentil)'],",
  "  ['Q3', 'Drittes Quartil (75. Perzentil)'],",
  "  ['Mean', 'Arithmetischer Mittelwert'],",
  "  ['SD', 'Standardabweichung'],",
  "  ['Minimum', 'Kleinster auswertbarer Wert'],",
  "  ['Maximum', 'Größter auswertbarer Wert'],",
  "  ['Missing Information', 'Anzahl der Fälle ohne auswertbaren Wert für dieses Merkmal.'],",
  "  ['N', 'In der Regel Fälle mit auswertbarem Wert. Bei der Patientenzahl: eindeutige Patient:innen.'],",
  "  ['n', 'Bei Ja/Nein-Merkmalen: Fälle mit dem Merkmal. Bei MRP-Gesamtzahlen: Anzahl der Medikationsprobleme.']",
  "]);",
  "",
  "const femaleProportion = 'Anteil weiblicher Fälle unter den Fällen mit auswertbarem Geschlecht';",
  "const femaleNotes = new Map([",
  "  ['Proportion (estimate)', femaleProportion],",
  "  ['Proportion (lower bound 95% CI)', `Untere 95-%-Konfidenzgrenze: ${femaleProportion}`],",
  "  ['Proportion (upper bound 95% CI)', `Obere 95-%-Konfidenzgrenze: ${femaleProportion}`]",
  "]);",
  "",
  "const diagnosisNotes = new Map([",
  "  ['Number of different diagnoses (different full-length ICD-10-GM) per case [during hospital stay]', {",
  "    'Missing Information': 'Fälle ohne Diagnose im Krankenhausaufenthalt mit prüfbarer Endständigkeit im ICD-10-GM-Jahreskatalog',",
  "    N: 'Fälle mit mindestens einer Diagnose im Krankenhausaufenthalt mit prüfbarer Endständigkeit',",
  "    Median: 'Median der Anzahl unterschiedlicher endständiger ICD-10-GM-Codes pro Fall'",
  "  }],",
  "  ['Number of different diagnoses (different 3-character-truncated ICD-10-GM) per case [during hospital stay]', {",
  "    'Missing Information': 'Fälle ohne auswertbaren ICD-10-GM-Code im Krankenhausaufenthalt',",
  "    N: 'Fälle mit mindestens einem auswertbaren ICD-10-GM-Code im Krankenhausaufenthalt',",
  "    Median: 'Median der Anzahl unterschiedlicher ICD-10-GM-Dreizeichenkategorien pro Fall'",
  "  }]",
  "]);",
  "",
  "function missingNote(measure) {",
  "  if (/first completed MedA.*(?:before|at).*first operation start/i.test(measure)) {",
  "    return 'Fälle ohne vergleichbaren Zeitpunkt der ersten abgeschlossenen MedA oder des ersten auswertbaren OP-Beginns im selben Krankenhausfall.';",
  "  }",
  "  if (/Days until.*first completed/i.test(measure)) {",
  "    return 'Fälle, für die das Zeitintervall nicht berechnet werden kann. Erforderlich sind der angegebene Aufnahmezeitpunkt und der Zeitpunkt der ersten abgeschlossenen MedA.';",
  "  }",
  "  if (/UCUM unit and numeric value/i.test(measure)) {",
  "    return 'Fälle ohne passenden Laborbefund im angegebenen Zeitraum, ohne auswertbaren numerischen Messwert oder ohne passende UCUM-Einheit.';",
  "  }",
  "  if (/^Gender\\b/i.test(measure)) return 'Fälle ohne auswertbares dokumentiertes Geschlecht.';",
  "  if (/^Age at hospital admission/i.test(measure)) return 'Fälle ohne berechenbares Alter bei Krankenhausaufnahme.';",
  "  return `Fälle ohne auswertbare Angabe zu „${measure}“.`;",
  "}",
  "",
  "function cellNote(label, section, header) {",
  "  if (section === 'Cases deceased during hospital stay') {",
  "    return {",
  "      'Missing Information': 'Always 0.',",
  "      N: 'All hospital cases in the respective group.',",
  "      n: 'Cases with a documented death time during the hospital stay, including admission and discharge, or with death recorded as the discharge disposition for that case. If the death date is only known to the month, the entire month must fall within the stay to count based on the death date alone.'",
  "    }[header];",
  "  }",
  "  if (label === 'Female gender') return femaleNotes.get(header);",
  "  if (label === 'Overall' && diagnosisNotes.has(section)) return diagnosisNotes.get(section)[header];",
  "  if (label === 'Overall' && section === 'Age at hospital admission, in years' && header === 'Median') {",
  "    return 'Median des Alters bei Krankenhausaufnahme in Jahren';",
  "  }",
  "  if (label === 'Number of patients' && header === 'N') {",
  "    return 'Eindeutige Patient:innen in der ausgewählten Kohorte';",
  "  }",
  "  if (label.startsWith('Total algorithmic MRPs at the first completed MedA') && header === 'n') {",
  "    return 'Summe gespeicherter algorithmischer MRP der ersten abgeschlossenen MedA in dieser Zeitkategorie, einschließlich MRP ohne abgeschlossene Prüfung';",
  "  }",
  "}",
  "",
  "function isProportion(value, header) {",
  "  return Boolean(value) && header.startsWith('Proportion (') && Number.isFinite(Number(value));",
  "}",
  "",
  "function formatCell(value, header) {",
  "  if (!value) return '';",
  "  if (isProportion(value, header)) {",
  "    return proportionFormat.format(Number(value));",
  "  }",
  "  if (numericStatistics.has(header) && value.trim() && Number.isFinite(Number(value))) {",
  "    return statisticFormat.format(Number(value));",
  "  }",
  "  return formatDates(value);",
  "}",
  "const controls = fields.map(([field, title], index) => {",
  "  const label = document.createElement('label');",
  "  label.textContent = title;",
  "  const select = label.appendChild(document.createElement('select'));",
  "  document.querySelector('.filters').append(label);",
  "  select.addEventListener('change', () => render(index + 1));",
  "  return select;",
  "});",
  "const viewport = document.querySelector('.table');",
  "const detailsDialog = document.querySelector('#report-details');",
  "const openDetails = document.querySelector('#open-details');",
  "openDetails.onclick = () => detailsDialog.showModal();",
  "const tooltip = document.querySelector('#tooltip');",
  "let tooltipTarget;",
  "",
  "function setTooltip(element, heading, text = '') {",
  "  element.classList.add('has-tooltip');",
  "  element.tabIndex = 0;",
  "  element.dataset.tooltip = heading;",
  "  element.dataset.tooltipText = text;",
  "}",
  "",
  "function hideTooltip() {",
  "  tooltipTarget?.removeAttribute('aria-describedby');",
  "  tooltipTarget = undefined;",
  "  tooltip.hidden = true;",
  "}",
  "",
  "function showTooltip(event) {",
  "  const target = event.target.closest('[data-tooltip]');",
  "  if (!target || target === tooltipTarget) return;",
  "  hideTooltip();",
  "  tooltipTarget = target;",
  "  const heading = document.createElement('span');",
  "  heading.className = 'tooltip-heading';",
  "  // Keep the time window visible without burying the category in a long title.",
  "  const context = [];",
  r"---(  heading.textContent = target.dataset.tooltip.replace(/ \[([^\]]{60,})\]/g, (_, text) => {
    context.push(text);
    return '';
  });)---",
  "  tooltip.replaceChildren(heading);",
  "  if (target.dataset.warning) {",
  "    const warning = document.createElement('div');",
  "    warning.className = 'warning-reason';",
  "    warning.textContent = target.dataset.warning;",
  "    tooltip.append(warning);",
  "  }",
  "  for (const text of context) {",
  "    const detail = document.createElement('div');",
  "    detail.textContent = text;",
  "    tooltip.append(detail);",
  "  }",
  "  if (target.dataset.tooltipText) {",
  "    for (const part of target.dataset.tooltipText.split(/\\r?\\n---\\r?\\n/)) {",
  "      const explanation = document.createElement('div');",
  "      explanation.textContent = part;",
  "      tooltip.append(explanation);",
  "    }",
  "  }",
  "  tooltip.hidden = false;",
  "  target.setAttribute('aria-describedby', tooltip.id);",
  "  const position = target.getBoundingClientRect();",
  "  // Keep the popup touching its cell so moving into it cannot cross another row.",
  "  const below = window.innerHeight - position.bottom;",
  "  const above = position.top;",
  "  tooltip.style.maxHeight = `${Math.max(above, below) - 6}px`;",
  "  tooltip.scrollTop = 0;",
  "  const left = Math.max(12, Math.min(position.left, window.innerWidth - tooltip.offsetWidth - 12));",
  "  const top = tooltip.offsetHeight <= below - 6 ? position.bottom : position.top - tooltip.offsetHeight;",
  "  tooltip.style.left = `${left}px`;",
  "  tooltip.style.top = `${top}px`;",
  "}",
  "",
  "viewport.addEventListener('pointerover', showTooltip);",
  "viewport.addEventListener('focusin', showTooltip);",
  "function leaveTooltip(event) {",
  "  if (tooltipTarget && !tooltipTarget.contains(event.relatedTarget) &&",
  "      !tooltip.contains(event.relatedTarget) && tooltipTarget !== document.activeElement) hideTooltip();",
  "}",
  "viewport.addEventListener('pointerout', leaveTooltip);",
  "tooltip.addEventListener('pointerleave', leaveTooltip);",
  "viewport.addEventListener('focusout', () => {",
  "  if (!tooltip.matches(':hover')) hideTooltip();",
  "});",
  "window.addEventListener('scroll', event => {",
  "  if (event.target !== tooltip) hideTooltip();",
  "}, {capture: true, passive: true});",
  "window.addEventListener('resize', hideTooltip);",
  "document.addEventListener('keydown', event => {",
  "  if (event.key === 'Escape') hideTooltip();",
  "});",
  "",
  "function rowNumber(excelRow) {",
  "  const number = document.createElement('span');",
  "  number.className = 'excel-row';",
  "  number.setAttribute('aria-label', 'Excel-Zeile ' + excelRow);",
  "  number.textContent = excelRow;",
  "  return number;",
  "}",
  "",
  "let selectionVersion = 0;",
  "async function render(resetFrom = 0, selection) {",
  "  const version = ++selectionVersion;",
  "  closeCommentMenu();",
  "  hideTooltip();",
  "  let matches = views;",
  "  const changed = [];",

  "  fields.forEach(([field], index) => {",
  "    const select = controls[index];",
  "    if (index >= resetFrom) {",
  "      const current = selection?.[field] ?? select.value;",
  "      const options = [...new Set(matches.map(view => view.selection[field]))];",
  "      select.replaceChildren(...options.map(value => new Option(field === \"source\" ? sourceNames[value] : value, value)));",
  "      if (options.includes(current)) select.value = current;",
  "      else if (current && report.deliveries) changed.push(fields[index][1] + ': ' + current);",
  "    }",
  "    matches = matches.filter(view => view.selection[field] === select.value);",
  "  });",
  "  const view = matches[0];",
  "  showExclusions(view.selection.source);",
  "  document.querySelector('#selection').textContent = view.selection.title;",
  "  const fileIntegrity = document.querySelector(\"#file-integrity\");",
  "  const delivery = deliveries[view.selection.site];",

  "  const checks = delivery?.checks ?? report.checks;",
  "  if (delivery) document.querySelector('#run').textContent = delivery.path;",
  "  const state = checks[view.file] ?? \"Ohne Prüfsumme\";",
  "  const warning = issues.length > 0 || (Object.keys(checks).length > 0 && state !== verified);",
  "  openDetails.classList.toggle('integrity-warning', warning);",
  "  openDetails.textContent = warning ? 'Details · Dateiprüfung beachten' : 'Details';",
  "  fileIntegrity.hidden = Object.keys(checks).length === 0;",
  "  fileIntegrity.classList.toggle(\"integrity-warning\", state !== verified);",
  "  fileIntegrity.textContent = state + \" — \" + view.file;",
  "  document.querySelector('#period').textContent = formatDates(view.selection.period);",
  "  document.querySelector('#ward').textContent = view.selection.ward_description;",
  "  if (report.review) return renderReview(view, version);",
  "  const head = document.querySelector('thead');",
  "  head.replaceChildren();",
  "  const heading = head.insertRow();",
  "  for (const header of view.headers) {",
  "    const cell = document.createElement('th');",
  "    cell.scope = 'col';",
  "    const target = standardCommentCell(view, header);",
  "    cell.textContent = target.value;",
  "    setTooltip(cell, header, columnNotes.get(header));",
  "    commentable(cell, target);",
  "    heading.append(cell);",
  "  }",
  "  const body = document.querySelector('tbody');",
  "  body.replaceChildren();",
  "  viewport.scrollTo(0, 0);",
  "  const status = document.querySelector('#status');",
  "  status.textContent = changed.length ? 'Auswahl nicht geliefert. Ersetzt wurde ' + changed.join(', ') : '';",
  "  if (typeof DecompressionStream !== 'function') {",
  "    status.textContent = 'Öffnen Sie die Ansicht in einem aktuellen Browser.';",
  "    return;",
  "  }",
  "  let rows;",
  "  try {",
  "    rows = await decodeRows(view);",
  "  } catch {",
  "    if (version === selectionVersion) status.textContent = 'Diese Tabelle konnte nicht gelesen werden.';",
  "    return;",
  "  }",
  "  if (version !== selectionVersion) return;",
  "  const sections = report.sections ?? {};",
  "  const previous = report.previousSections ?? {};",
  "  const usePrevious = Object.entries(previous).some(([r, path]) => [path].flat().at(-1) === rows[r - 5]?.[0]?.trim() && [sections[r]].flat().at(-1) !== rows[r - 5]?.[0]?.trim());",
  "  let baseSection = [];",
  "  let section = [];",
  "  let measure = \"\";",
  "  // The result CSV retains Excel rows 5 onward, including empty rows.",
  "  for (const [index, values] of rows.entries()) {",
  "    const excelRow = index + 5;",
  "    if (values.every(value => !value)) continue;",
  "    const row = body.insertRow();",
  "    row.dataset.excelRow = excelRow;",
  "    const [label, ...statistics] = values;",
  "    const path = [usePrevious ? previous[excelRow] ?? sections[excelRow] : sections[excelRow]].flat();",
  "    const matchesTemplate = path.at(-1) === label?.trim();",
  "    if (label && statistics.every(value => !value)) {",
  "      const subgroup = /^Cases with (?:male|female|gender)/i.test(label);",
  "      if (matchesTemplate) section = path;",
  "      else if (subgroup) section = [...baseSection, label];",
  "      else if (/^(Overall|all|any)$/i.test(label) && rows[index - 1]?.slice(1).every(value => !value)) {",
  "        section = [...baseSection, label];",
  "      } else section = [label];",
  "      if (!subgroup) baseSection = section;",
  "      if (!subgroup && label !== 'Overall') measure = label;",
  "      row.className = 'group-heading';",
  "      const heading = document.createElement('th');",
  "      heading.scope = 'row';",
  "      heading.append(rowNumber(excelRow), label);",
  "      setTooltip(heading, formatDates(section.join(' · ')));",
  "      row.append(heading);",
  "      commentable(heading, standardCommentCell(view, view.headers[0], excelRow, values));",
  "      for (const header of view.headers.slice(1)) {",
  "        const cell = row.insertCell();",
  "        cell.setAttribute('aria-label', header + ', Excel-Zeile ' + excelRow);",
  "        commentable(cell, standardCommentCell(view, header, excelRow, values));",
  "      }",
  "      continue;",
  "    }",
  "    // Generic labels are shared by many measurements. Only use the template path",
  "    // if its heading matches the current delivery; otherwise keep the CSV context.",
  "    const generic = /^(Overall$|Cases aged)/i.test(label);",
  "    const matchingSection = section.every((part, i) => part === path[i]) || path.includes(section.at(-1));",
  "    const parts = matchesTemplate && (!generic || matchingSection) ? path : [...section, label];",
  "    const fullMeasure = formatDates([...new Set(parts.filter(Boolean))].join(' · '));",
  "    values.forEach((value, index) => {",
  "      const header = view.headers[index];",
  "      const cell = row.insertCell();",
  "      const target = standardCommentCell(view, header, excelRow, values);",
  "      cell.textContent = target.value;",
  "      if (index === 0) cell.prepend(rowNumber(excelRow));",
  "      const heading = index > 0 ? fullMeasure + ' · ' + header : fullMeasure;",
  "      const rules = delivery?.rules ?? report.countRules;",
  "      const source = rules?.rows?.[excelRow - 1];",
  "      const rule = rules?.texts?.[source]?.[header];",
  "      const filter = rules?.filters?.[excelRow - 1];",
  "      const note = !rules && ['Missing Information', 'N', 'n'].includes(header) ? 'Für diesen Lauf wurden keine Zählregeln archiviert.' : rule ? rule + (filter ? '\\nSubgroup: ' + filter : '') : index === 0 ? '' : cellNote(label, measure, header) ??",
  "        (header === 'Missing Information' ? missingNote(fullMeasure) : columnNotes.get(header) ?? header);",
  "      const availability = !value ? 'Für diese Spalte ist hier keine Statistik ausgewiesen.' :",
  "        value === 'NA' ? 'Statistik nicht verfügbar.' : '';",
  "      const unrounded = isProportion(value, header) ? `Ungerundet: ${value.replace('.', ',')}` : '';",
  "      const description = [value ? note : '', availability, unrounded].filter(Boolean).join('\\n');",
  "      setTooltip(cell, heading, description);",
  "      commentable(cell, target);",
  "    });",
  "  }",
  "  showFindings(view, body);",
  "  updateProgress();",
  "  compareRows(view, rows, version);",
  "}",
  r"---(
function showFindings(view, body) {
  const panel = document.querySelector('#plausibility');
  const results = panel.querySelector('ul');
  results.replaceChildren();
  panel.querySelector('summary').textContent = 'Plausibilität · ' + view.findings.length + ' Hinweise zur Auswahl';
  for (const finding of view.findings) {
    const item = document.createElement('li');
    const cell = body.querySelector('[data-excel-row="' + finding.row + '"]')?.cells[view.headers.indexOf(finding.column)];
    if (cell) {
      cell.classList.add('integrity-warning');
      const reason = finding.rule + ' · ' + finding.observed;
      cell.dataset.warning = [cell.dataset.warning, reason].filter(Boolean).join('\n');
      const button = document.createElement('button');
      button.textContent = 'Zeile ' + finding.row + ' · ' + finding.column;
      button.onclick = () => {
        detailsDialog.close();
        cell.tabIndex = -1;
        cell.focus();
        cell.scrollIntoView({block: 'center', inline: 'center'});
      };
      item.append(button);
    }
    item.append(' ' + finding.rule + ' · ' + finding.observed);
    results.append(item);
  }
}
)---",
  cohortCommentCsvScript,
  cohortCommentsScript,
  "// cohort-review",
  "// cohort-summary",
  "openReport().catch(error => { document.querySelector('#status').textContent = error.message; });",
  "</script>",
  "</html>"
)

cohortSourceDirs <- function(directory) {
  paths <- file.path(directory, c("regular", "broad_consent"))
  paths[dir.exists(paths)]
}

loadCohortAggregation <- function(assets, env = parent.frame()) {
  for (file in c("select-cohort-template.R", "cohort-pooling.R", "aggregate-cohort.R")) {
    sys.source(file.path(assets, file), env)
  }
  context <- env$cohortAggregationContext(assets)
  context$sections <- cohortSectionPaths(env$selectCohortTemplate(assets), context$template)
  context
}

# Read from the same extracted snapshot as the viewer, even for synced folders.
cohortDelivery <- function(directory, run, context) {
  archive <- run$archive
  run$archive <- directory
  tryCatch(
    {
      rows <- readCohortDelivery(run, context$template, context$rules)
      if (!dir.exists(archive)) data.table::set(rows, j = "delivery_hash", value = digest::digest(file = archive, algo = "sha256"))
      rows
    },
    error = identity
  )
}

singleCohortTables <- function(run, context, delivery) {
  cohortWorkbookData(run, context$assets, context, list(delivery))
}

writeSingleCohortWorkbook <- function(tables, html_path) {
  writeCohortWorkbook(tables, paste0(tools::file_path_sans_ext(html_path), ".xlsx"))
}

renderCohortDirectory <- function(directory, html_path, run_name, origin = NULL, context = NULL, run = NULL, joint = FALSE) {
  source_dirs <- cohortSourceDirs(directory)
  if (!length(source_dirs)) stop("Expected regular/ or broad_consent/ in cohort result", call. = FALSE)
  checks <- checkCohortFiles(directory)
  rule_path <- file.path(directory, "count_rules.json")
  rules <- if (file.exists(rule_path)) jsonlite::read_json(rule_path, simplifyVector = FALSE)
  reviewing <- !is.null(context$review)
  if (reviewing && identical(rules$template, cohortTemplates[["review"]])) {
    stop("Biometrie-Review benötigt eine Ausleitung aus 2.3.0.", call. = FALSE)
  }
  cohort <- readCohortTables(source_dirs, allow_missing = TRUE, rules = rules, review_context = if (reviewing) context)
  if (!length(cohort$views)) stop("No readable cohort manifests", call. = FALSE)
  missing <- cohort$members[!file.exists(cohort$members)]
  if (length(missing)) {
    message("Missing cohort files: ", paste(file.path(basename(dirname(missing)), basename(missing)), collapse = ", "))
  }


  tables <- delivery <- NULL
  if (!is.null(context) && !reviewing) {
    delivery <- cohortDelivery(directory, run, context)
    if (!joint) tables <- singleCohortTables(run, context, delivery)
  }
  report <- NULL
  publishReport(html_path, function(path) {
    report <<- writeCohortHTML(cohort$views, sub("^Cohort_Description_", "", run_name), path, checks,
      rules = rules, origin = origin, tables = tables, context = context, exclusions = cohort$exclusions
    )
  })
  if (!is.null(tables)) writeSingleCohortWorkbook(tables, html_path)
  if (joint) report$delivery <- delivery
  invisible(report)
}

renderCohortArchive <- function(archive, html_path, origin, context, run, joint) {
  members <- reportZipMembers(archive)
  directory <- tempfile("cohort-result-")
  if (!dir.create(directory, mode = "0700")) stop("Could not create temporary directory", call. = FALSE)
  on.exit(unlink(directory, recursive = TRUE))

  files <- members[members %in% c("count_rules.json", "SHA256SUMS", "run_summary.csv", "README.txt") |
    grepl("^(regular|broad_consent)/[^/]+[.]csv$", members)]
  extractReportFiles(archive, files, directory)
  run_name <- tools::file_path_sans_ext(basename(archive))
  renderCohortDirectory(directory, html_path, run_name, origin, context, run, joint)
}

writeCohortComparison <- function(results, reports, destination, input, context) {
  deliveries <- list()
  views <- list()
  for (index in seq_len(nrow(results))) {
    site <- results$group[index]
    report <- reports[[index]]
    status <- if (is.null(report)) {
      "Nicht lesbar"
    } else if (any(vapply(report$views, function(view) !view$file %in% names(report$checks), logical(1)))) {
      "Fehlende Prüfsummen"
    } else if (any(unlist(report$checks) != "Prüfsumme stimmt überein")) {
      "Dateiprüfung beachten"
    } else {
      "Eingelesen"
    }
    deliveries[[site]] <- list(
      path = results$path[index], status = status, run = report$run,
      rules = report$countRules, checks = report$checks, exclusions = report$exclusions
    )
    for (view in report$views) {
      view$selection$site <- site
      views[[length(views) + 1L]] <- view
    }
  }
  if (!length(views)) return(invisible(NULL))
  tables <- NULL
  if (!is.null(context) && is.null(context$review)) {
    tables <- cohortWorkbookData(results, context$assets, context, lapply(reports, "[[", "delivery"))
    tables <- includeMissingSites(tables, results, input, destination)
    exclusions <- attr(tables, "zip_exclusions")
    for (site in names(exclusions)) deliveries[[site]]$zipExclusion <- exclusions[[site]]
  }
  filename <- if (is.null(context$review)) "Standortvergleich.html" else "Biometrie_Review.html"
  publishReport(file.path(destination, filename), function(path) {
    writeCohortHTML(views, "Standortvergleich", path, rules = NULL, deliveries = deliveries, tables = tables, context = context)
  })
  if (!is.null(tables)) writeCohortWorkbook(tables, file.path(destination, "outputGlobal_Gesamt.xlsx"))
}

renderCohortInput <- function(input, target = NULL, mode = "grouped", assets = NULL, review = FALSE) {
  env <- environment(renderCohortInput)
  context <- if (review) {
    for (script in c("select-cohort-template.R", "cohort-review.R")) sys.source(file.path(assets, script), env)
    cohortReviewContext(assets)
  } else if (!is.null(assets)) loadCohortAggregation(assets, env)
  input <- normalizePath(input, mustWork = TRUE)
  extracted <- if (any(file.exists(file.path(cohortSourceDirs(input), "cohort_manifest.csv")))) "Kohortenbeschreibung.html"
  results <- reportInputs(input, target, "^Cohort_Description_.*[.]zip$", mode, extracted)
  if (review) results$output <- paste0(tools::file_path_sans_ext(results$output), "_Review.html")
  if (dir.exists(results$archive[1L])) {
    return(renderCohortDirectory(input, results$output, basename(input), context = context, run = results))
  }
  joint <- mode == "grouped" && dir.exists(input) && !review
  if (is.null(target)) target <- input
  combine <- function(runs, reports, destination) writeCohortComparison(runs, reports, destination, input, context)
  renderReportRuns(results, mode, target, function(run) {
    origin <- if (run$group != ".") list(group = run$group, path = run$path)
    report <- renderCohortArchive(run$archive, run$output, origin, context, run, joint)
    if (joint && nrow(results) == 1L) combine(results, list(report), target)
    report
  }, combine)
}

if (sys.nframe() == 0L) {
  script <- normalizePath(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1L]))
  assets <- dirname(script)
  helper <- file.path(assets, "report-inputs.R")
  if (!file.exists(helper)) helper <- file.path(assets, "../../../..", "report-inputs.R")
  sys.source(helper, envir = environment())
  for (package in c("data.table", "jsonlite", "base64enc", "digest")) {
    if (!requireNamespace(package, quietly = TRUE)) stop("Missing R package: ", package, call. = FALSE)
  }
  cli <- commandArgs(trailingOnly = TRUE)
  args <- reportArguments(cli[cli != "--review"])
  args$review <- "--review" %in% cli
  if (args$review || file.exists(file.path(assets, "aggregate-cohort.R"))) args$assets <- assets
  do.call(renderCohortInput, args)
}
