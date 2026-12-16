#' Find an Original FHIR Value in a Local Raw Snapshot
#'
#' Finds matching technical row IDs in the pseudonymized snapshot and verifies
#' only the corresponding raw values with the existing column rules.
#' The caller must select the correct raw snapshot and matching rule sources,
#' INTERPOLAR version and configuration. Database access is read-only. Mapping
#' rules and lossy transformations are deliberately unsupported.
#'
#' @param source_connection Dedicated PostgreSQL connection without an active transaction.
#' @param pseudonym_connection Separate connection to the matching pseudonymized snapshot.
#' @param pseudonym_schema Schema containing the pseudonymized views.
#' @param pseudonym One non-empty pseudonym or relative FHIR reference.
#' @param table_name Base FHIR table name, without the view prefix or version suffix.
#' @param column_name Column containing the pseudonymized value.
#' @param project_root Repository root containing the original rule sources.
#' @param source_schema Schema containing raw snapshot views.
#' @param source_view_prefix Prefix of raw snapshot views.
#' @param rules Optional rules loaded with `loadPseudonymizationRules()`.
#' @param encounter_identifier_system Original configured encounter identifier system.
#' @param chunk_size Maximum source rows read per block.
#' @return A list with status, distinct original values and patient assignments,
#'   source release version, package version and missing_ids for skipped technical IDs.
#' @export
depseudonymizeSnapshotValue <- function(
  source_connection, pseudonym, table_name, column_name, project_root = ".",
  source_schema = "db2dataprocessor_out", source_view_prefix = "v_",
  rules = NULL, encounter_identifier_system = NULL,
  chunk_size = DEFAULT_SNAPSHOT_CHUNK_SIZE, pseudonym_connection, pseudonym_schema = source_schema
) {
  for (value in list(pseudonym, table_name, column_name)) {
    if (!is.character(value) || length(value) != 1L || is.na(value) || !nzchar(value)) {
      stop("Pseudonym, table and column must each be one non-empty string.")
    }
  }
  requests <- data.frame(table = table_name, column = column_name, pseudonym = pseudonym)
  batch <- depseudonymizeSnapshotValues(
    source_connection, requests, project_root, source_schema, source_view_prefix,
    rules, encounter_identifier_system, chunk_size, pseudonym_connection, pseudonym_schema
  )
  rows <- batch$results
  batch$results <- NULL
  batch$status <- rows$status[1L]
  batch$patient_status <- rows$patient_status[1L]
  batch$matches <- data.table::data.table(
    original_value = rows$original_value, patient_id = rows$patient_id
  )
  batch$matches <- batch$matches[!is.na(rows$original_value), , drop = FALSE]
  batch
}

#' Look up a batch of local FHIR pseudonyms
#'
#' @inheritParams depseudonymizeSnapshotValue
#' @param requests Data frame with text columns table, column and pseudonym.
#'   Optional scope is value (default) or case for encounter.enc_id.
#' @return Version information, results, missing_ids and current raw case tables
#'   indexed by request number. Case selection requires a unique patient and encounter.
#' @export
depseudonymizeSnapshotValues <- function(
  source_connection, requests, project_root = ".",
  source_schema = "db2dataprocessor_out", source_view_prefix = "v_",
  rules = NULL, encounter_identifier_system = NULL,
  chunk_size = DEFAULT_SNAPSHOT_CHUNK_SIZE, pseudonym_connection, pseudonym_schema = source_schema
) {
  required <- c("table", "column", "pseudonym")
  if (
    !is.data.frame(requests) ||
    !(identical(names(requests), required) || identical(names(requests), c(required, "scope"))) ||
    !nrow(requests) || !all(vapply(requests, is.character, logical(1)))
  ) {
    stop("Expected at least one request with columns table;column;pseudonym and optional scope.")
  }
  scope <- if ("scope" %in% names(requests)) requests$scope else rep("value", nrow(requests))
  case_requests <- which(scope == "case")
  invalid <- which(!scope %in% c("", "value", "case") |
    (scope == "case" & (requests$table != "encounter" | requests$column != "enc_id")) |
    !grepl("^[A-Za-z][A-Za-z0-9_]*$", requests$table) |
    !grepl("^[A-Za-z][A-Za-z0-9_]*$", requests$column) |
    is.na(requests$pseudonym) | !nzchar(trimws(requests$pseudonym)))
  if (length(invalid)) stop("Invalid request number ", invalid[1L], ".")
  chunk_size <- validateSnapshotChunkSize(chunk_size)
  # A dedicated read-only transaction protects the source snapshot.
  DBI::dbBegin(source_connection)
  on.exit(DBI::dbRollback(source_connection), add = TRUE)
  DBI::dbExecute(source_connection, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
  DBI::dbBegin(pseudonym_connection)
  on.exit(DBI::dbRollback(pseudonym_connection), add = TRUE)
  DBI::dbExecute(pseudonym_connection, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
  release_version <- getSnapshotReleaseVersion(source_connection, source_schema)
  if (
    identical(getSnapshotDatabaseContentType(source_connection, source_schema), "pseudonymized_snapshot") ||
    !identical(getSnapshotDatabaseContentType(pseudonym_connection, pseudonym_schema), "pseudonymized_snapshot") ||
    !identical(getSnapshotReleaseVersion(pseudonym_connection, pseudonym_schema), release_version)
  ) {
    stop("Expected a raw and a pseudonymized snapshot with matching release versions.")
  }
  if (is.null(rules)) {
    sources <- getDefaultSnapshotPseudonymizationRuleSources(project_root)
    rules <- loadPseudonymizationRules(
      sources$table_descriptions, sources$snapshot_extensions,
      encounter_identifier_system = encounter_identifier_system
    )
  }
  # Scan each table/column once, then restore input order including duplicate requests.
  groups <- split(seq_len(nrow(requests)), paste(requests$table, requests$column, sep = "."))
  lookups <- lapply(groups, function(indices) {
    first <- indices[1L]
    tryCatch(
      lookupSnapshotColumn(
        source_connection, source_schema, pseudonym_connection, pseudonym_schema, source_view_prefix, rules,
        requests$table[first], requests$column[first], requests$pseudonym[indices], indices, chunk_size
      ),
      error = function(e) stop("Lookup failed for request ", first, ". Check snapshot pair, technical IDs and column rules.", call. = FALSE)
    )
  })
  results <- data.table::rbindlist(lapply(lookups, `[[`, "results"))
  missing_ids <- data.table::rbindlist(lapply(lookups, `[[`, "missing_ids"))
  cases <- list()
  if (length(case_requests)) {
    results$case_status <- "not_requested"
    tables <- NULL
    for (index in case_requests) {
      selected <- results$request == index
      hit <- results[selected, , drop = FALSE]
      status <- "unresolved"
      if (nrow(hit) == 1L && hit$status == "unique" && hit$patient_status == "unique") {
        if (is.null(tables)) {
          tables <- snapshotCaseTables(
            source_connection, pseudonym_connection, source_schema,
            pseudonym_schema, source_view_prefix, rules
          )
        }
        case <- tryCatch(
          selectSnapshotCase(source_connection, pseudonym_connection, tables, hit, chunk_size),
          error = function(e) stop("Case verification failed for request ", index, ".", call. = FALSE)
        )
        status <- case$status
        cases[[as.character(index)]] <- case$tables
        missing_ids <- unique(data.table::rbindlist(list(missing_ids, case$missing_ids)))
      }
      results$case_status[selected] <- status
    }
  }
  if (nrow(missing_ids)) data.table::setorder(missing_ids, request, technical_id)
  data.table::setorder(results, request)
  list(
    results = results, cases = cases, missing_ids = missing_ids, release_version = release_version,
    package_version = as.character(utils::packageVersion("pseudonym")),
    compatibility = "Caller must verify snapshot provenance, rules and configuration."
  )
}

lookupSnapshotColumn <- function(source_connection, source_schema, pseudonym_connection, pseudonym_schema, source_view_prefix,
  rules, table_name, column_name, pseudonym, indices, chunk_size) {
  table_rules <- getPseudonymizationRulesForTable(rules, table_name, source = "fhir")
  relation_name <- paste0(source_view_prefix, table_name)
  fields <- snapshotRelationFields(source_connection, relation_name, source_schema)
  column_rules <- getPseudonymizationColumnRules(table_rules, table_name)
  selected <- column_rules[column_rules$COLUMN_NAME == column_name, ]
  if (nrow(selected) != 1L || !column_name %in% fields) {
    stop("Expected one explicit rule for an existing FHIR column.")
  }
  if (
    !identical(selected$FHIR_EXPRESSION, "id") &&
    !isFhirReferenceExpression(selected$FHIR_EXPRESSION)
  ) {
    stop("This operation supports FHIR resource IDs and references only.")
  }
  actions <- vapply(splitRuleList(selected$PSEUDONYMIZATION_RULE), function(rule) {
    parsePseudonymizationRuleCall(rule)$action
  }, character(1))
  resultRows <- function(index, status, patient_status = "not_applicable",
                         original_value = NA_character_, patient_id = NA_character_) {
    data.table::data.table(
      request = index, table = table_name, column = column_name,
      status = status, patient_status = patient_status, original_value = original_value,
      patient_id = patient_id
    )
  }
  if (length(actions) == 1L && actions[[1L]] == "keep") return(list(results = resultRows(indices, "unchanged")))
  if (any(!actions %in% c("cryptoHash", "pseudonymize"))) return(list(results = resultRows(indices, "unsupported_rule")))
  hits <- data.table::data.table(key_id = integer(), original_value = character(), patient_id = character())
  spec <- getBroadConsentResourceSpec(table_rules, fields)
  patient_column <- spec$patient
  patient_independent <- spec$resource %in% c("Location", "Medication")
  if (!patient_independent && is.na(patient_column)) {
    stop("Patient-dependent resource lacks a supported patient relationship.")
  }
  # Read only the value, its condition dependencies, and the patient relationship.
  needed <- c(column_name, if (!patient_independent) patient_column)
  for (rule in splitRuleList(selected$PSEUDONYMIZATION_RULE)) {
    condition <- getRuleCondition(parsePseudonymizationRuleCall(rule))
    if (!is.na(condition) && nzchar(condition)) {
      parts <- splitRuleArguments(condition, separator = "&")
      for (part in parts) {
        field <- sub("(\\s|==).*$", "", part)
        dependency <- findConditionColumnName(field, selected$FHIR_EXPRESSION, column_rules)
        if (is.na(dependency) || !dependency %in% fields) {
          stop("A condition dependency is absent from the source.")
        }
        needed <- c(needed, dependency)
      }
    }
  }
  id <- snapshotTechnicalRowIdColumn(table_name)
  # A single resource may occupy several rows. Keep every matching row ID,
  # including historical versions, and verify the value against its own key.
  keys <- unique(pseudonym)
  pseudo_query <- paste0(
    "SELECT ", snapshotSelectColumns(pseudonym_connection, c(id, column_name), "p"),
    " FROM ", snapshotQualifiedName(pseudonym_connection, relation_name, pseudonym_schema), " p",
    " WHERE ", snapshotQuotedColumn(pseudonym_connection, column_name, "p"),
    " IN (", paste0("$", seq_along(keys), collapse = ","), ")"
  )
  cursor <- DBI::dbSendQuery(pseudonym_connection, pseudo_query, params = as.list(keys))
  on.exit(if (DBI::dbIsValid(cursor)) DBI::dbClearResult(cursor), add = TRUE)
  raw_query <- paste0(
    "SELECT ", snapshotSelectColumns(source_connection, unique(c(id, needed)), "s"),
    " FROM ", snapshotQualifiedName(source_connection, relation_name, source_schema), " s",
    " WHERE ", snapshotQuotedColumn(source_connection, id, "s"), " IN ("
  )
  missing_blocks <- list()
  repeat {
    candidates <- unique(DBI::dbFetch(cursor, n = min(chunk_size, 5000L)))
    if (!nrow(candidates)) break
    ids <- candidates[[id]]
    if (anyNA(ids) || anyDuplicated(ids)) stop("Invalid technical row IDs.")
    rows <- DBI::dbGetQuery(source_connection,
      paste0(raw_query, paste0("$", seq_along(ids), collapse = ","), ")"),
      params = as.list(ids)
    )
    if (anyDuplicated(rows[[id]]) || any(!rows[[id]] %in% ids)) {
      stop("Technical row IDs do not match the raw snapshot.")
    }
    # Some rows (e.g. refreshed consents) exist only in the pseudonymized snapshot.
    absent <- !ids %in% rows[[id]]
    if (any(absent)) {
      missing_blocks[[length(missing_blocks) + 1L]] <- data.table::data.table(
        key_id = match(candidates[[column_name]][absent], pseudonym),
        technical_id = as.character(ids[absent])
      )
      if (!nrow(rows)) next
      ids <- ids[!absent]
      candidates <- candidates[!absent, , drop = FALSE]
    }
    matches <- matchSnapshotPseudonym(data.table::as.data.table(rows), column_name, selected, column_rules, pseudonym)
    expected <- candidates[[column_name]][match(matches[[id]], ids)]
    if (nrow(matches) != length(ids) || !identical(pseudonym[matches$.lookup_key], expected)) {
      stop("Candidate verification failed.")
    }
    patient_ids <- if (patient_independent) rep(NA_character_, nrow(matches)) else {
      normalizeSnapshotLookupReference(matches[[patient_column]])
    }
    hits <- unique(data.table::rbindlist(list(hits, data.table::data.table(
      key_id = matches$.lookup_key,
      original_value = as.character(matches[[column_name]]), patient_id = patient_ids
    ))))
  }
  DBI::dbClearResult(cursor)
  known <- character()
  ids <- unique(stats::na.omit(hits$patient_id))
  if (length(ids)) {
    patient_relation <- snapshotQualifiedName(
      source_connection, paste0(source_view_prefix, "patient"), source_schema
    )
    # Bind patient IDs separately so SQL text never includes original identifiers.
    known <- DBI::dbGetQuery(source_connection, paste0(
      "SELECT DISTINCT pat_id FROM ", patient_relation, " WHERE pat_id IN (",
      paste0("$", seq_along(ids), collapse = ","), ")"
    ), params = as.list(ids))$pat_id
  }
  request_keys <- match(pseudonym, pseudonym)
  by_key <- split(seq_len(nrow(hits)), hits$key_id)
  missing <- unique(data.table::rbindlist(missing_blocks))
  missing_ids <- NULL
  if (nrow(missing)) {
    # Expand repeated requests only after deduplicating across fetch blocks.
    missing_ids <- merge(
      data.table::data.table(key_id = request_keys, request = indices),
      missing,
      by = "key_id", allow.cartesian = TRUE
    )
    missing_ids <- data.table::data.table(
      request = missing_ids$request, table = table_name, column = column_name,
      technical_id_column = id, technical_id = missing_ids$technical_id
    )
  }
  incomplete <- request_keys %in% missing$key_id
  results <- data.table::rbindlist(lapply(seq_along(indices), function(i) {
    position <- by_key[[as.character(request_keys[i])]]
    if (!length(position)) {
      return(resultRows(indices[i], if (incomplete[i]) "missing_raw_row" else "not_found"))
    }
    values <- hits$original_value[position]
    patients <- hits$patient_id[position]
    status <- if (length(unique(values)) == 1L) "unique" else "multiple"
    if (incomplete[i]) status <- "partial"
    patient_status <- if (patient_independent) {
      "not_applicable"
    } else if (anyNA(patients) || any(!patients %in% known)) {
      "missing_relationship"
    } else if (length(unique(patients)) == 1L) "unique" else "multiple"
    resultRows(indices[i], status, patient_status, values, patients)
  }))
  list(results = results, missing_ids = missing_ids)
}

# Keep the block operation separate so rule equivalence can be tested without a DB.
matchSnapshotPseudonym <- function(rows, column_name, selected, column_rules, pseudonym) {
  transformed <- applyRuleListToColumn(
    rows, rows, column_name, selected$FHIR_EXPRESSION,
    selected$PSEUDONYMIZATION_RULE, column_rules
  )
  keys <- match(as.character(transformed), pseudonym)
  keep <- which(!is.na(keys))
  result <- data.table::as.data.table(as.data.frame(rows)[keep, , drop = FALSE])
  result$.lookup_key <- keys[keep]
  result
}

# Archived INTERPOLAR snapshots also contain local IDs with underscores.
# Accept these only for lookup, without changing Broad Consent eligibility.
normalizeSnapshotLookupReference <- function(values, resource_type = "Patient") {
  ids <- normalizeBroadConsentReference(values, resource_type)
  local <- is.na(ids) & grepl("_", values, fixed = TRUE)
  if (any(local)) {
    candidates <- extractFhirReferenceId(values[local], resource_type)
    candidates[!grepl("^[A-Za-z0-9._-]+$", candidates)] <- NA_character_
    ids[local] <- candidates
  }
  ids
}
