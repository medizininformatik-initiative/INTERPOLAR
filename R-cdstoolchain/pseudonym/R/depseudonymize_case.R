# Case selection needs both snapshots. The existing single-value lookup collapses
# repeated rows, whereas a clinical export must retain every selected raw row.
snapshotCaseTables <- function(raw, pseudo, raw_schema, pseudo_schema, prefix, rules) {
  tables <- list()
  bases <- unique(tolower(rules$TABLE_OR_RESOURCE[which(rules$SOURCE == "fhir")]))
  for (base in bases) {
    table_rules <- getPseudonymizationRulesForTable(rules, base, "fhir")
    case_column <- grep("_encounter_calculated_ref$", table_rules$COLUMN_NAME, value = TRUE)
    if (!length(case_column) && !base %in% c("patient", "medication", "location")) next
    view <- paste0(prefix, base, SNAPSHOT_LAST_VERSION_SUFFIX)
    if (!snapshotRelationExists(pseudo, view, pseudo_schema)) {
      if (snapshotRelationExists(pseudo, paste0(prefix, base), pseudo_schema)) {
        stop("Missing current-version view for ", base)
      }
      next
    }
    fields <- snapshotRelationFields(raw, view, raw_schema)
    spec <- getBroadConsentResourceSpec(table_rules, fields)
    if (is.na(spec$id) || (length(case_column) && is.na(spec$patient))) stop("Missing case metadata.")
    tables[[base]] <- list(
      raw = getBroadConsentCurrentRelation(raw, base, raw_schema, prefix),
      pseudo = getBroadConsentCurrentRelation(pseudo, base, pseudo_schema, prefix),
      id = spec$id, patient = spec$patient, case = unique(case_column),
      rules = getPseudonymizationColumnRules(table_rules, base)
    )
  }
  if (!all(c("patient", "encounter") %in% names(tables))) stop("Missing current patient or encounter data.")
  tables
}

# Use each column's configured hash length and reference handling.
snapshotCaseHash <- function(spec, column, values) {
  rule <- spec$rules[spec$rules$COLUMN_NAME == column, ]
  if (nrow(rule) != 1L || !parsePseudonymizationRuleCall(rule$PSEUDONYMIZATION_RULE)$action %in% c("cryptoHash", "pseudonymize")) {
    stop("Expected a hashed case key.")
  }
  rows <- data.table::as.data.table(stats::setNames(list(values), column))
  applyRuleListToColumn(rows, rows, column, rule$FHIR_EXPRESSION, rule$PSEUDONYMIZATION_RULE, spec$rules)
}

selectSnapshotCase <- function(raw, pseudo, tables, hit, chunk_size) {
  patient <- hit$patient_id
  anchor <- DBI::dbGetQuery(raw, paste0(
    "SELECT DISTINCT enc_main_encounter_calculated_ref, enc_patient_ref FROM ",
    tables$encounter$raw, " WHERE enc_id = $1"
  ), params = list(hit$original_value))
  main <- unique(normalizeSnapshotLookupReference(anchor$enc_main_encounter_calculated_ref, "Encounter"))
  unresolved <- list(status = "unresolved", tables = NULL, missing_ids = NULL)
  if (
    length(main) != 1L || is.na(main) || main == "invalid" ||
    !identical(unique(normalizeSnapshotLookupReference(anchor$enc_patient_ref)), patient)
  ) {
    return(unresolved)
  }

  missing <- list()
  # Filter in the selected (possibly Broad Consent) snapshot first. Never
  # broaden a missing reference to all data of the same patient.
  readTable <- function(base, targets = NULL) {
    spec <- tables[[base]]
    if (is.null(spec) || (!length(spec$case) && !length(targets))) return(NULL)
    key <- snapshotTechnicalRowIdColumn(base)
    quote <- function(name) snapshotQuotedColumn(pseudo, name)
    inValues <- function(column, values, start = 0L) {
      paste0(quote(column), " IN (", paste0("$", start + seq_along(values), collapse = ","), ")")
    }
    if (length(spec$case)) {
      cases <- snapshotCaseHash(spec, spec$case, c(main, paste0("Encounter/", main)))
      patients <- snapshotCaseHash(spec, spec$patient, c(patient, paste0("Patient/", patient)))
      where <- paste(inValues(spec$case, cases), "AND", inValues(spec$patient, patients, length(cases)))
      params <- c(cases, patients)
    } else {
      params <- snapshotCaseHash(spec, spec$id, targets)
      where <- inValues(spec$id, params)
    }
    candidates <- DBI::dbGetQuery(pseudo, paste0(
      "SELECT DISTINCT ", quote(key), ", ", quote(spec$id), " FROM ", spec$pseudo, " WHERE ", where
    ), params = as.list(params))
    if (!nrow(candidates)) return(NULL)
    ids <- candidates[[key]]
    if (anyNA(ids) || anyDuplicated(ids)) stop("Invalid case row IDs.")
    blocks <- split(ids, ceiling(seq_along(ids) / min(chunk_size, 5000L)))
    data.table::rbindlist(lapply(blocks, function(block) {
      rows <- DBI::dbGetQuery(raw, paste0(
        "SELECT * FROM ", spec$raw, " WHERE ", snapshotQuotedColumn(raw, key),
        " IN (", paste0("$", seq_along(block), collapse = ","), ")"
      ), params = as.list(block))
      if (anyDuplicated(rows[[key]])) stop("Ambiguous case row IDs.")
      absent <- block[!block %in% rows[[key]]]
      if (length(absent)) {
        missing[[length(missing) + 1L]] <<- data.table::data.table(
          request = hit$request, table = base, column = spec$id,
          technical_id_column = key, technical_id = as.character(absent)
        )
      }
      if (!nrow(rows)) return(NULL)
      expected <- candidates[[spec$id]][match(rows[[key]], ids)]
      if (anyNA(expected) || !identical(snapshotCaseHash(spec, spec$id, rows[[spec$id]]), expected)) {
        stop("Case resource verification failed.")
      }
      valid <- if (length(spec$case)) {
        normalizeSnapshotLookupReference(rows[[spec$patient]]) == patient &
          normalizeSnapshotLookupReference(rows[[spec$case]], "Encounter") == main
      } else rows[[spec$id]] %in% targets
      if (!isTRUE(all(valid))) stop("Case ownership verification failed.")
      rows
    }))
  }
  data <- list(encounter = readTable("encounter"), patient = readTable("patient", patient))
  if (!all(c(main, hit$original_value) %in% data$encounter$enc_id) || !length(data$patient$pat_id)) {
    unresolved$missing_ids <- data.table::rbindlist(missing)
    return(unresolved)
  }
  for (base in setdiff(names(tables), c("encounter", "patient", "medication", "location"))) {
    data[[base]] <- readTable(base)
  }
  references <- function(values, type) {
    setdiff(unique(normalizeSnapshotLookupReference(values, type)), c(NA_character_, "invalid"))
  }
  data$location <- readTable("location", references(data$encounter$enc_location_ref, "Location"))
  meds <- SNAPSHOT_MEDICATION_REFERENCE_SPECS
  pending <- references(unlist(lapply(seq_len(nrow(meds)), function(i) {
    data[[meds$table_name[i]]][[meds$reference_column[i]]]
  })), "Medication")
  seen <- character()
  while (length(pending)) {
    drugs <- readTable("medication", pending)
    if (!length(drugs)) break
    data$medication <- data.table::rbindlist(list(data[["medication"]], drugs))
    seen <- union(seen, pending)
    pending <- setdiff(references(drugs[[SNAPSHOT_MEDICATION_INGREDIENT_REFERENCE_COLUMN]], "Medication"), seen)
  }
  list(
    status = if (length(missing)) "partial" else "selected",
    tables = Filter(length, data), missing_ids = data.table::rbindlist(missing)
  )
}
