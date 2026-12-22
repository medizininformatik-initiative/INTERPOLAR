# The review compares two fixed specifications. The normal renderer and the
# calculation package still select their released workbook independently.
cohortReviewContext <- function(assets) {
  paths <- file.path(assets, cohortTemplates)
  if (!all(file.exists(paths))) stop("Review requires both V20 and V21 in ", assets)
  sheets <- c("IP-weit (lokal expandiert)", "INTERPOLARweite Population (MA)")
  read <- function(path, sheet) {
    fields <- if (sheet == sheets[1]) c("Metric ID", "Gender group", "Age group") else "N [unweighted]"
    cells <- readCohortSheet(path, sheet, c("Characteristic", "Missing Information", fields))
    cells <- as.matrix(cells)
    cells[is.na(cells)] <- ""
    cells[] <- gsub("&#10;", "\n", cells, fixed = TRUE)
    cells
  }
  styles <- openxlsx::loadWorkbook(paths[2])$styleObjects
  build <- function(sheet) {
    local <- sheet == sheets[1]
    old <- if (local) reference else read(paths[1], sheet)
    new <- read(paths[2], sheet)
    # V21 appends one global measure. Label edits require explicit markers below.
    if (
      nrow(new) != nrow(old) + as.integer(!local) ||
      (local && !identical(unname(old[, 24:26]), unname(new[, 24:26]))) ||
      !identical(old[4, 1:17], new[4, 1:17])
    ) {
      stop("Incompatible V20/V21 row or column layout on ", sheet)
    }
    meta <- if (local) 15:16 else 13:14
    rules <- max(meta) + 1:3
    if (!local) old <- rbind(old, rep("", ncol(old)))
    # Column T describes result cells. The independent legend in the same
    # rows has its own highlights, so its changes cannot be attached to a metric.
    kinds <- matrix("", nrow(new), 2)
    palette <- c(FFFFE0B2 = "C", FFD6EDFF = "T", FFFFF1A8 = "D", FFCDEED8 = "NEW")
    for (style in styles
    ) {
      if (style$sheet != sheet) next
      color <- style$style$fill$fillFg
      if (length(color) != 1L || !color %in% names(palette)) next
      use <- which(style$cols %in% meta)
      kinds[cbind(style$rows[use], match(style$cols[use], meta))] <- palette[color]
    }
    for (row in 5:nrow(new)) {
      tags <- strsplit(new[row, 20], ", *")[[1L]]
      if (identical(tags, "NEW") && !nzchar(old[row, 1])) next
      fields <- sub(":[TDC]$", "", tags)
      allowed <- if (local) c("Missing", new[4, 3:14]) else c("Missing", "N", "n", new[4, 8:11])
      markers <- if (local) 2:14 else 5:11
      changed <- c(
        c("Missing", "N", "n")[old[row, rules] != new[row, rules]],
        allowed[old[row, markers] != new[row, markers]]
      )
      allowed <- c(allowed, "Characteristic")
      if (old[row, 1] != new[row, 1]) changed <- c(changed, "Characteristic")
      # Value is the per-case quantity in S (global Q), not a binary numerator.
      if ("Value" %in% fields) {
        changed[changed == "n"] <- "Value"
        allowed <- c(allowed, "Value")
      }
      if (anyDuplicated(fields) || any(fields == tags) || !all(fields %in% allowed) || !all(changed %in% fields)) {
        stop("Invalid or missing change marker on ", sheet, " T", row)
      }
    }
    template <- data.frame(
      excel_row = seq_len(nrow(new)), label = new[, 1],
      metric = if (local) suppressWarnings(as.integer(new[, 24])) else NA_integer_
    )
    sections <- cohortSectionPaths(paths[2], template, sheet)
    # A new standalone measure has no predecessor in the previous subgroup.
    for (row in which(new[, 20] == "NEW")) sections[[as.character(row)]] <- new[row, 1]
    list(
      sheet = sheet, sections = sections,
      rows = encodeCohortRows(list(old = old, current = new, meta = kinds))
    )
  }
  reference <- read(paths[1], sheets[1])
  local <- build(sheets[1])
  global <- build(sheets[2])
  list(
    assets = assets, review = list(local = local, global = global),
    labels = trimws(reference[-(1:4), 1]), headers = c(reference[1, 1], reference[4, 2:14])
  )
}

checkCohortReviewInput <- function(table, context, path) {
  if (
    !identical(names(table), unname(context$headers)) ||
    !identical(trimws(table[["Characteristic"]]), unname(context$labels))
  ) {
    stop("Review requires the INTERPOLAR 2.3.0 row and column layout: ", path, call. = FALSE)
  }
}
