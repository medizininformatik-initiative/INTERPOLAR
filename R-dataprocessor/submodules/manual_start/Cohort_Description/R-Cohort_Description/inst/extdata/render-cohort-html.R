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
      # All per-case counts include zeros, independent of binary eligibility.
      compare(c(69, 87, 89), rep(73, 3), "N", "N", "=", "Abweichende Fallzahl bei Zählmerkmalen")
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


readCohortTables <- function(source_dirs, allow_missing = FALSE) {
  views <- list()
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
    members <- c(members, manifest_path, tables, file.path(directory, "cohort_quality.csv"))
    for (index in seq_len(nrow(manifest))) {
      table <- if (allow_missing && !file.exists(tables[index])) {
        data.table::data.table(Characteristic = character())
      } else {
        data.table::fread(tables[index], colClasses = "character", na.strings = NULL)
      }
      rows <- jsonlite::toJSON(as.matrix(table), na = "null")
      views[[length(views) + 1L]] <- list(
        selection = as.list(manifest[index, .(source, ward, phase, fas, title, period, ward_description)]),
        file = paste(basename(directory), manifest$file[index], sep = "/"),
        headers = names(table),
        rows = base64enc::base64encode(memCompress(charToRaw(enc2utf8(rows)), type = "gzip"))
      )
    }
  }
  list(views = views, members = members)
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

writeCohortHTML <- function(views, output_context, path, checks = NULL, asset_dir = NULL, rules = loadCohortRules(asset_dir)) {
  html <- cohortHTMLTemplate
  # Escape markup inside the JSON script element, including any closing script tag.
  data <- jsonlite::toJSON(list(run = output_context, views = views, checks = as.list(checks), countRules = rules), auto_unbox = TRUE, null = "null")
  data <- gsub("<", "\\\\u003c", data)
  html[html == "__COHORT_DATA__"] <- data
  writeLines(enc2utf8(html), path, useBytes = TRUE)
}

cohortCommentsScript <- r"---(
const comments = new Map();
const commentTargets = new WeakMap();
const commentMenu = document.querySelector('#comment-menu');
const commentEditor = document.querySelector('#comment-editor');
const commentOverview = document.querySelector('#comment-overview');
const commentInput = document.querySelector('#comment-text');
const openOverview = document.querySelector('#open-comment-overview');
let menuCell;
let editedTarget;
let editedCell;

function commentKey(target) {
  return JSON.stringify([report.run, ...fields.map(([field]) => target.selection[field]),
    target.type, target.row, target.column]);
}

function markComment(cell, target) {
  const hasComment = comments.has(commentKey(target));
  cell.classList.toggle('has-comment', hasComment);
  cell.querySelector('.comment-marker')?.remove();
  if (hasComment) {
    const marker = document.createElement('span');
    marker.className = 'comment-marker';
    marker.textContent = '◆';
    marker.setAttribute('aria-label', 'Kommentiert');
    cell.append(marker);
  }
}

function commentable(cell, view, type, row, column, value) {
  const target = {selection: view.selection, type, row, column, value};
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
  if (!commentTargets.has(cell)) return;
  event.preventDefault();
  if (!commentEditor.hidden) {
    commentInput.focus({preventScroll: true});
    return;
  }
  hideTooltip();
  menuCell = cell;
  const target = commentTargets.get(cell);
  commentMenu.textContent = comments.has(commentKey(target)) ? 'Kommentar bearbeiten …' : 'Kommentar hinzufügen …';
  const position = cell.getBoundingClientRect();
  const x = event.clientX || position.left;
  const y = event.clientY || position.bottom;
  commentMenu.hidden = false;
  commentMenu.style.left = Math.max(4, Math.min(x, innerWidth - commentMenu.offsetWidth - 4)) + 'px';
  commentMenu.style.top = Math.max(4, Math.min(y, innerHeight - commentMenu.offsetHeight - 4)) + 'px';
  commentMenu.focus({preventScroll: true});
}

function commentSelection({source, ward, phase, fas}) {
  return [sourceNames[source] ?? source, ward, phase, fas].filter(Boolean).join(' · ');
}

function commentCellLocation(target) {
  return target.row === '' ? target.column : 'Excel-Zeile ' + target.row + ' · ' + target.column;
}

function commentLocation(target) {
  return [commentSelection(target.selection), target.type, commentCellLocation(target)].join(' · ');
}

function commentCellValue(target) {
  return 'Zellwert: ' + (target.value || 'leer');
}

function editComment(cell) {
  editedTarget = commentTargets.get(cell);
  const existing = comments.get(commentKey(editedTarget));
  document.querySelector('#comment-selection').textContent = commentSelection(editedTarget.selection);
  document.querySelector('#comment-location').textContent = commentCellLocation(editedTarget);
  document.querySelector('#comment-value').textContent = commentCellValue(editedTarget);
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
  (editedCell.isConnected ? editedCell : openOverview).focus({preventScroll: true});
  editedCell = undefined;
  editedTarget = undefined;
}

function updateCommentOverviewButton() {
  openOverview.textContent = 'Kommentare prüfen (' + comments.size + ')';
}

function storeComment(text) {
  const target = editedTarget;
  const key = commentKey(target);
  if (text === null) comments.delete(key);
  else comments.set(key, {target, text});
  markComment(editedCell, target);
  updateCommentOverviewButton();
  closeCommentEditor();
}

function csvField(value) {
  value = String(value);
  // CSV quoting alone does not stop spreadsheets from evaluating formulas.
  if (/^\s*[=+@-]|^[\t\r\n]/.test(value)) value = "'" + value;
  return '"' + value.replaceAll('"', '""') + '"';
}

function downloadComments() {
  const rows = [['Lauf', 'Datenquelle', 'Station', 'Studie', 'FAS', 'Zieltyp', 'Excel-Zeile', 'Spalte', 'Zellwert', 'Kommentar']];
  for (const {target, text} of comments.values()) {
    rows.push([report.run, ...fields.map(([field]) => target.selection[field]),
      target.type, target.row, target.column, target.value, text]);
  }
  const csv = rows.map(row => row.map(csvField).join(';')).join('\r\n') + '\r\n';
  const url = URL.createObjectURL(new Blob(['\uFEFF', csv], {type: 'text/csv;charset=utf-8'}));
  const link = document.createElement('a');
  link.href = url;
  const filename = decodeURIComponent(window.location.pathname.split('/').pop());
  link.download = filename.replace(/\.html?$/i, '') + '_comments.csv';
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

async function goToComment(target) {
  commentOverview.close();
  if (!fields.every(([field], index) => controls[index].value === target.selection[field])) {
    await render(0, target.selection);
  }
  const key = commentKey(target);
  const cell = Array.from(viewport.querySelectorAll('th, td')).find(element => {
    const location = commentTargets.get(element);
    return location && commentKey(location) === key;
  });
  if (cell) {
    cell.scrollIntoView({block: 'center', inline: 'nearest'});
    editComment(cell);
  }
}

function showCommentOverview() {
  if (!commentEditor.hidden) {
    commentInput.focus({preventScroll: true});
    return;
  }
  const list = document.querySelector('#comment-list');
  list.replaceChildren();
  document.querySelector('#comment-summary').textContent = comments.size
    ? report.run + ' · ' + comments.size + (comments.size === 1 ? ' Kommentar' : ' Kommentare')
    : 'Für diesen Lauf wurden noch keine Kommentare erfasst.';
  document.querySelector('#download-comments').disabled = comments.size === 0;
  for (const {target, text} of comments.values()) {
    const item = document.createElement('li');
    const location = document.createElement('strong');
    const value = document.createElement('p');
    const message = document.createElement('p');
    const edit = document.createElement('button');
    location.textContent = commentLocation(target);
    value.textContent = commentCellValue(target);
    message.textContent = text;
    edit.type = 'button';
    edit.className = 'comment-icon-button';
    edit.textContent = '✎';
    edit.setAttribute('aria-label', 'Kommentar bearbeiten: ' + location.textContent);
    edit.title = 'Kommentar bearbeiten';
    edit.addEventListener('click', () => goToComment(target));
    item.append(location, edit, value, message);
    list.append(item);
  }
  commentOverview.showModal();
}

viewport.addEventListener('contextmenu', event => openCommentMenu(event, event.target.closest('th, td')));
viewport.addEventListener('click', event => {
  if (!window.getSelection()?.toString()) openCommentMenu(event, event.target.closest('th, td'));
});
viewport.addEventListener('keydown', event => {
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
commentInput.addEventListener('input', () => commentInput.setCustomValidity(''));
document.querySelector('#delete-comment').addEventListener('click', () => storeComment(null));
document.querySelector('#cancel-comment').addEventListener('click', closeCommentEditor);
commentEditor.addEventListener('keydown', event => {
  if (event.key === 'Escape') closeCommentEditor();
});
openOverview.addEventListener('click', showCommentOverview);
document.querySelector('#close-comment-overview').addEventListener('click', () => commentOverview.close());
document.querySelector('#download-comments').addEventListener('click', downloadComments);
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
  "main{display:flex;flex-direction:column;height:100dvh;margin:0 auto;padding:clamp(12px,2vw,32px)}",
  ".results{display:flex;flex:1;flex-direction:column;min-height:0}",
  "h1{font-size:clamp(1.7rem,4vw,2.6rem);margin:.2em 0}",
  "h2{font-size:1.15rem;margin:0}",
  "section{min-width:0;background:white;border:1px solid #d5e0e2;border-radius:12px;padding:clamp(12px,1.5vw,24px);margin-top:16px}",
  ".filters{display:grid;grid-template-columns:repeat(auto-fit,minmax(140px,1fr));gap:16px}",
  "select{margin-top:7px;display:block;width:100%;font:inherit;padding:8px;color:inherit}",
  ".integrity-warning{color:#762800;background:#fff2dc;border-left:4px solid #aa4b00;padding:6px 10px}",
  "#integrity-details{max-height:22vh;overflow:auto}",
  "p{color:#405961;margin:.5em 0}",
  "#status:empty{display:none}",
  ".scroll-controls{display:flex;align-items:center;gap:8px;margin:12px 0}",
  ".scroll-controls[hidden]{display:none}",
  ".scroll-controls input{min-width:0;max-width:28rem;flex:1;accent-color:#28616d}",
  ".scroll-controls button{font:inherit;padding:4px 12px}",
  ".table{flex:1;min-height:0;overflow:auto;border:1px solid #d5e0e2}",
  "table{width:100%;min-width:102rem;border-collapse:separate;border-spacing:0;table-layout:fixed;font-size:.875rem}",
  "th,td{text-align:right;padding:8px;border-bottom:1px solid #d5e0e2;overflow-wrap:anywhere}",
  "th{position:sticky;top:0;z-index:2;background:#e6eff1;vertical-align:bottom}",
  "th:first-child,td:first-child{position:sticky;left:0;width:clamp(9rem,27vw,24rem);text-align:left;border-right:1px solid #d5e0e2}",
  "th:first-child{z-index:3}",
  "td:first-child{z-index:1;background:#fff}",
  "tbody tr:nth-child(even) td{background:#f3f6f7}",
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
  "  position:fixed;z-index:5;max-width:min(24rem,calc(100vw - 24px));padding:8px 12px;",
  "  background:#163f48;color:white;border-radius:6px;pointer-events:none;",
  "  font-size:.875rem;overflow-wrap:anywhere;white-space:pre-line",
  "}",
  ".result-heading{display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap;",
  "  position:sticky;top:0;z-index:4;background:white}",
  ".comment-actions{display:flex;gap:8px;flex-wrap:wrap;margin-top:12px}",
  ".comment-button,#comment-menu,.comment-dialog button{font:inherit;color:inherit;padding:6px 10px}",
  "#comment-menu{position:fixed;z-index:6;background:white;border:1px solid #6b969e;border-radius:6px;box-shadow:0 3px 12px #163f4840}",
  "[aria-haspopup]:focus-visible{outline:2px solid #28616d;outline-offset:-2px}",
  ".comment-marker{color:#006173;font-size:.8em;margin-inline-start:.35em}",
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
  "#comment-list{list-style:none;padding:0;margin:0}",
  "#comment-list li{display:grid;grid-template-columns:minmax(0,1fr) auto;align-items:center;",
  "  column-gap:12px;border-top:1px solid #d5e0e2;padding:12px 0}",
  "#comment-list p{grid-column:1 / -1;white-space:pre-wrap;margin:0}",
  "</style>",
  "<main><header><h1>Kohortenbeschreibung</h1><p id=\"run\"></p>",
  "  <p>Per Klick oder Rechtsklick auf eine Zelle kannst du einen Kommentar hinzufügen.",
  "  Unter <strong>Kommentare prüfen</strong> kannst du alle Kommentare ansehen und als CSV herunterladen.",
  "  Lade die geprüfte CSV anschließend in die Nextcloud hoch.</p>",
  "</header>",
  "<section class=\"filters\" aria-label=\"Auswahl\"></section>",
  "<section class=\"results\">",
  "  <div class=\"result-heading\">",
  "    <h2 id=\"selection\">Ergebnisse</h2>",
  "    <button type=\"button\" class=\"comment-button\" id=\"open-comment-overview\">Kommentare prüfen (0)</button>",
  "  </div>",
  "  <details id=\"integrity-details\" hidden><summary></summary><ul></ul></details>",
  "  <p id=\"file-integrity\" hidden></p>",
  "  <p id=\"period\"></p><p id=\"ward\"></p><p id=\"status\" role=\"status\"></p>",
  "  <div class=\"scroll-controls\" hidden>",
  "    <button type=\"button\" id=\"scroll-left\" aria-label=\"Spalten nach links scrollen\">←</button>",
  "    <input id=\"scroll-x\" type=\"range\" min=\"0\" max=\"0\" value=\"0\" aria-label=\"Horizontale Tabellenposition\">",
  "    <button type=\"button\" id=\"scroll-right\" aria-label=\"Spalten nach rechts scrollen\">→</button>",
  "  </div>",
  "  <div class=\"table\" tabindex=\"0\" role=\"region\" aria-labelledby=\"selection\">",
  "    <table><thead></thead><tbody></tbody></table>",
  "  </div>",
  "</section>",
  "</main>",
  "<button type=\"button\" id=\"comment-menu\" hidden></button>",
  "<div id=\"comment-editor\" class=\"comment-dialog\" role=\"dialog\" aria-labelledby=\"comment-editor-title\" hidden>",
  "  <h2 id=\"comment-editor-title\">Zellkommentar</h2>",
  "  <p><span id=\"comment-selection\"></span><br><span id=\"comment-location\"></span></p>",
  "  <p id=\"comment-value\"></p>",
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
  "    <h2 id=\"comment-overview-title\">Kommentare des gesamten Laufs</h2>",
  "    <button type=\"button\" id=\"close-comment-overview\" class=\"comment-icon-button\"",
  "      aria-label=\"Übersicht schließen\" title=\"Übersicht schließen\" autofocus>×</button>",
  "  </div>",
  "  <p id=\"comment-summary\"></p>",
  "  <p>Prüfe die Kommentare und Zellwerte vor dem CSV-Download.</p>",
  "  <div class=\"comment-actions\">",
  "    <button type=\"button\" id=\"download-comments\">CSV herunterladen</button>",
  "  </div>",
  "  <ul id=\"comment-list\"></ul>",
  "</dialog>",
  "<div id=\"tooltip\" role=\"tooltip\" hidden></div>",
  "<script type=\"application/json\" id=\"cohort-data\">",
  "__COHORT_DATA__",
  "</script>",
  "<script>",
  "const report = JSON.parse(document.querySelector('#cohort-data').textContent);",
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
  "const fields = [['source','Datenquelle'],['ward','Station'],['phase','Studie'],['fas','FAS']];",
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
  "const scrollControls = document.querySelector('.scroll-controls');",
  "const scrollPosition = document.querySelector('#scroll-x');",
  "const left = document.querySelector('#scroll-left');",
  "const right = document.querySelector('#scroll-right');",
  "",
  "function syncScrollControls() {",
  "  const max = viewport.scrollWidth - viewport.clientWidth;",
  "  const position = Math.round(viewport.scrollLeft);",
  "  scrollControls.hidden = max <= 0;",
  "  scrollPosition.max = max;",
  "  scrollPosition.value = position;",
  "  left.disabled = position <= 0;",
  "  right.disabled = position >= max;",
  "}",
  "",
  "scrollPosition.addEventListener('input', () => { viewport.scrollLeft = Number(scrollPosition.value); });",
  "left.addEventListener('click', () => viewport.scrollBy(-Math.max(160, viewport.clientWidth / 3), 0));",
  "right.addEventListener('click', () => viewport.scrollBy(Math.max(160, viewport.clientWidth / 3), 0));",
  "viewport.addEventListener('scroll', syncScrollControls, {passive: true});",
  "new ResizeObserver(syncScrollControls).observe(viewport);",
  "",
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
  "  heading.textContent = target.dataset.tooltip;",
  "  tooltip.replaceChildren(heading);",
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
  "  const left = Math.max(12, Math.min(position.left, window.innerWidth - tooltip.offsetWidth - 12));",
  "  const below = position.bottom + 6;",
  "  const top = below + tooltip.offsetHeight <= window.innerHeight",
  "    ? below : Math.max(6, position.top - tooltip.offsetHeight - 6);",
  "  tooltip.style.left = `${left}px`;",
  "  tooltip.style.top = `${top}px`;",
  "}",
  "",
  "viewport.addEventListener('pointerover', showTooltip);",
  "viewport.addEventListener('focusin', showTooltip);",
  "viewport.addEventListener('pointerout', event => {",
  "  if (tooltipTarget?.contains(event.target) && !tooltipTarget.contains(event.relatedTarget) &&",
  "      tooltipTarget !== document.activeElement) hideTooltip();",
  "});",
  "viewport.addEventListener('focusout', hideTooltip);",
  "window.addEventListener('scroll', hideTooltip, {capture: true, passive: true});",
  "window.addEventListener('resize', hideTooltip);",
  "viewport.addEventListener('keydown', event => {",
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
  "  fields.forEach(([field], index) => {",
  "    const select = controls[index];",
  "    if (index >= resetFrom) {",
  "      const current = selection?.[field] ?? select.value;",
  "      const options = [...new Set(matches.map(view => view.selection[field]))];",
  "      select.replaceChildren(...options.map(value => new Option(field === \"source\" ? sourceNames[value] : value, value)));",
  "      if (options.includes(current)) select.value = current;",
  "    }",
  "    matches = matches.filter(view => view.selection[field] === select.value);",
  "  });",
  "  const view = matches[0];",
  "  document.querySelector('h2').textContent = view.selection.title;",
  "  const fileIntegrity = document.querySelector(\"#file-integrity\");",
  "  const state = report.checks[view.file] ?? \"Ohne Prüfsumme\";",
  "  fileIntegrity.hidden = Object.keys(report.checks).length === 0;",
  "  fileIntegrity.classList.toggle(\"integrity-warning\", state !== verified);",
  "  fileIntegrity.textContent = state + \" — \" + view.file;",
  "  document.querySelector('#period').textContent = formatDates(view.selection.period);",
  "  document.querySelector('#ward').textContent = view.selection.ward_description;",
  "  const head = document.querySelector('thead');",
  "  head.replaceChildren();",
  "  const heading = head.insertRow();",
  "  for (const header of view.headers) {",
  "    const cell = document.createElement('th');",
  "    cell.scope = 'col';",
  "    cell.textContent = header;",
  "    if (header === 'Characteristic') cell.textContent = 'Excel-Zeile / ' + header;",
  "    setTooltip(cell, header, columnNotes.get(header));",
  "    commentable(cell, view, 'Spaltenkopf', '', header, cell.textContent);",
  "    heading.append(cell);",
  "  }",
  "  const body = document.querySelector('tbody');",
  "  body.replaceChildren();",
  "  viewport.scrollTo(0, 0);",
  "  syncScrollControls();",
  "  const status = document.querySelector('#status');",
  "  status.textContent = '';",
  "  if (typeof DecompressionStream !== 'function') {",
  "    status.textContent = 'Öffnen Sie die Ansicht in einem aktuellen Browser.';",
  "    return;",
  "  }",
  "  let rows;",
  "  try {",
  "    const bytes = Uint8Array.from(atob(view.rows), byte => byte.charCodeAt(0));",
  "    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate'));",
  "    rows = await new Response(stream).json();",
  "  } catch {",
  "    if (version === selectionVersion) status.textContent = 'Diese Tabelle konnte nicht gelesen werden.';",
  "    return;",
  "  }",
  "  if (version !== selectionVersion) return;",
  "  let section = \"\";",
  "  let measure = \"\";",
  "  // The result CSV retains Excel rows 5 onward, including empty rows.",
  "  for (const [index, values] of rows.entries()) {",
  "    const excelRow = index + 5;",
  "    if (values.every(value => !value)) continue;",
  "    const row = body.insertRow();",
  "    const [label, ...statistics] = values;",
  "    if (label && statistics.every(value => !value)) {",
  "      section = label;",
  "      if (!/^Cases with (?:male|female|gender)/i.test(label)) measure = label;",
  "      row.className = 'group-heading';",
  "      const heading = document.createElement('th');",
  "      heading.scope = 'row';",
  "      heading.append(rowNumber(excelRow), label);",
  "      setTooltip(heading, formatDates(label));",
  "      row.append(heading);",
  "      commentable(heading, view, 'Abschnitt', excelRow, view.headers[0], label);",
  "      for (const header of view.headers.slice(1)) {",
  "        const cell = row.insertCell();",
  "        cell.setAttribute('aria-label', header + ', Excel-Zeile ' + excelRow);",
  "        commentable(cell, view, 'Datenzelle', excelRow, header, '');",
  "      }",
  "      continue;",
  "    }",
  "    values.forEach((value, index) => {",
  "      const header = view.headers[index];",
  "      const cell = row.insertCell();",
  "      const displayedValue = formatCell(value, header);",
  "      cell.textContent = displayedValue;",
  "      if (index === 0) cell.prepend(rowNumber(excelRow));",
  "      const subgroup = /^(Overall|Cases aged|Cases with (?:male|female|gender))/i.test(label);",
  "      const fullMeasure = formatDates([measure, section, subgroup ? '' : label]",
  "        .filter((part, index, parts) => part && parts.indexOf(part) === index).join(' · '));",
  "      const heading = formatDates([fullMeasure, subgroup ? label : '', index > 0 ? header : '']",
  "        .filter(Boolean).join(' · '));",
  "      const rules = report.countRules;",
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
  "      commentable(cell, view, 'Datenzelle', excelRow, header, displayedValue);",
  "    });",
  "  }",
  "  syncScrollControls();",
  "}",
  cohortCommentsScript,
  "render();",
  "</script>",
  "</html>"
)

if (sys.nframe() == 0L) {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) > 1L) stop("Usage: Rscript render-cohort-html.R [result-directory]", call. = FALSE)
  result_dir <- normalizePath(if (length(args)) args[[1L]] else ".", mustWork = TRUE)
  for (package in c("data.table", "jsonlite", "base64enc", "digest")) {
    if (!requireNamespace(package, quietly = TRUE)) stop("Missing R package: ", package, call. = FALSE)
  }
  source_dirs <- file.path(result_dir, c("regular", "broad_consent"))
  source_dirs <- source_dirs[dir.exists(source_dirs)]
  if (!length(source_dirs)) stop("Expected regular/ or broad_consent/ in ", result_dir, call. = FALSE)
  checks <- checkCohortFiles(result_dir)
  cohort <- readCohortTables(source_dirs, allow_missing = TRUE)
  if (!length(cohort$views)) stop("No readable cohort manifests", call. = FALSE)
  output_context <- sub("^Cohort_Description_", "", basename(result_dir))
  html_path <- file.path(result_dir, "Kohortenbeschreibung.html")
  temporary_html <- tempfile(".cohort-", tmpdir = result_dir)
  tryCatch(
    {
      rule_path <- file.path(result_dir, "count_rules.json")
      rules <- if (file.exists(rule_path)) jsonlite::read_json(rule_path, simplifyVector = FALSE)
      writeCohortHTML(cohort$views, output_context, temporary_html, checks, rules = rules)
      if (!file.rename(temporary_html, html_path)) stop("Could not publish ", html_path, call. = FALSE)
    },
    finally = unlink(temporary_html)
  )
  cat(html_path, "\n", sep = "")
}
