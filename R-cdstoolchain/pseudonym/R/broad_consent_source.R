getBroadConsentCurrentRelation <- function(connection, table_name, source_schema,
  source_view_prefix = "v_", last_version_suffix = SNAPSHOT_LAST_VERSION_SUFFIX) {
  last <- paste0(source_view_prefix, table_name, last_version_suffix)
  if (!snapshotRelationExists(connection, last, source_schema)) {
    stop("Consent evaluation requires a current-version view: ", last)
  }
  snapshotQualifiedName(connection, last, source_schema)
}

normalizeBroadConsentReference <- function(values, resource_type = "Patient") {
  values <- sub("^\\[[^]]+\\]", "", as.character(values))
  values <- sub(paste0("^(", resource_type, "/[A-Za-z0-9.-]+)/_history/[A-Za-z0-9.-]+$"), "\\1", values)
  values <- extractFhirReferenceId(values, resource_type)
  valid <- !is.na(values) & grepl("^[A-Za-z0-9.-]+$", values)
  values[!valid] <- NA_character_
  values
}

readBroadConsentProvisions <- function(rows) {
  columns <- c(
    consent_id = "cons_id", declared_at = "cons_datetime", status = "cons_status",
    system = "cons_provision_provision_code_system", code = "cons_provision_provision_code_code",
    type = "cons_provision_provision_type", start = "cons_provision_provision_period_start",
    end = "cons_provision_provision_period_end"
  )
  if (!all(unname(columns) %in% names(rows))) stop("Consent table lacks required provision columns.")
  result <- data.table::as.data.table(rows[, unname(columns), drop = FALSE])
  data.table::setnames(result, unname(columns), names(columns))
  # PostgreSQL timestamp columns arrive as POSIXct. Do not silently parse
  # unexpected text columns and risk losing precision or conversion failures.
  if (
    !inherits(result$declared_at, "POSIXct") || !inherits(result$start, "POSIXct") ||
    !inherits(result$end, "POSIXct")
  ) {
    stop("Expected timestamp columns in the Consent source.")
  }
  result$start <- etlutils::as.DateWithTimezone(result$start)
  result$end <- etlutils::as.DateWithTimezone(result$end)
  child_columns <- unname(columns[c("system", "code", "type", "start", "end")])
  is_root <- rowSums(!is.na(rows[, child_columns, drop = FALSE])) == 0L
  result$level <- ifelse(is_root, 1L, 2L)
  root_columns <- c(type = "cons_provision_type", start = "cons_provision_period_start", end = "cons_provision_period_end")
  for (name in names(root_columns)) {
    column <- root_columns[[name]]
    if (!column %in% names(rows)) next
    values <- rows[[column]][is_root]
    if (name != "type") {
      if (!inherits(values, "POSIXct")) stop("Expected timestamp columns in the Consent source.")
      values <- etlutils::as.DateWithTimezone(values)
    }
    result[[name]][is_root] <- values
  }
  result
}

# The adapter uses keyset batches, not OFFSET or one query per patient.
# Current-version source views prevent superseded Consent versions from
# resurrecting permissions. Temporary results are connection-local only.
prepareBroadConsentSelection <- function(
  connection, source_schema, evaluation_date, chunk_size, review,
  source_view_prefix = "v_", last_version_suffix = SNAPSHOT_LAST_VERSION_SUFFIX
) {
  consent_relation <- getBroadConsentCurrentRelation(connection, "consent", source_schema, source_view_prefix, last_version_suffix)
  encounter_relation <- getBroadConsentCurrentRelation(connection, "encounter", source_schema, source_view_prefix, last_version_suffix)
  patient_relation <- getBroadConsentCurrentRelation(connection, "patient", source_schema, source_view_prefix, last_version_suffix)
  root_columns <- intersect(
    c("cons_provision_type", "cons_provision_period_start", "cons_provision_period_end"),
    DBI::dbListFields(connection, DBI::SQL(consent_relation))
  )
  root_select <- if (length(root_columns)) paste0(
    ", ", paste(snapshotQuotedColumn(connection, root_columns), collapse = ", ")
  ) else ""
  reference <- broadConsentReferenceIdExpression(connection, "cons_patient_ref", resource_type = "Patient")
  snapshotProgress("Checking Broad Consent patient references")
  invalid_references <- DBI::dbGetQuery(connection, paste0(
    "SELECT COUNT(*) AS n FROM ", consent_relation,
    " WHERE (cons_status NOT IN ('draft', 'proposed', 'rejected', 'inactive', 'entered-in-error') ",
    "OR cons_status IS NULL) AND (",
    reference, " IS NULL OR ", reference, " !~ '^[A-Za-z0-9.-]+$')"
  ))$n
  if (invalid_references > 0) {
    stop("Potentially effective Consent resources have unresolvable patient references; restrictions cannot be assigned safely.")
  }
  snapshotAllowTemporarySourceTables(connection)
  # Validate ownership across the entire current Consent relation before
  # splitting patients into blocks. Other valid documents cannot cure ambiguity.
  snapshotProgress("Checking Broad Consent document ownership")
  ambiguous_name <- basename(tempfile("broad_consent_ambiguous_patients_"))
  ambiguous_table <- snapshotQualifiedName(connection, ambiguous_name)
  DBI::dbExecute(connection, paste0(
    "CREATE TEMP TABLE ", ambiguous_table, " AS WITH owners AS (SELECT DISTINCT cons_id, ",
    reference, " AS patient_id, (cons_status NOT IN ('draft', 'proposed', 'rejected', 'inactive', 'entered-in-error') ",
    "OR cons_status IS NULL) AS potentially_effective FROM ", consent_relation,
    "), ambiguous AS (SELECT cons_id FROM owners GROUP BY cons_id ",
    "HAVING bool_or(potentially_effective) AND (COUNT(DISTINCT patient_id) > 1 ",
    "OR bool_or(patient_id IS NULL OR patient_id !~ '^[A-Za-z0-9.-]+$'))) ",
    "SELECT DISTINCT patient_id FROM owners JOIN ambiguous USING (cons_id) WHERE patient_id IS NOT NULL"
  ))
  on.exit(DBI::dbRemoveTable(connection, ambiguous_name), add = TRUE)
  DBI::dbExecute(connection, paste0("CREATE UNIQUE INDEX ON ", ambiguous_table, " (patient_id)"))
  DBI::dbExecute(connection, paste0("ANALYZE ", ambiguous_table))
  table_name <- basename(tempfile("broad_consent_intervals_"))
  table <- snapshotQualifiedName(connection, table_name)
  DBI::dbExecute(connection, paste0(
    "CREATE TEMP TABLE ", table,
    " (patient_id text NOT NULL, start date NOT NULL, \"end\" date NOT NULL)"
  ))
  complete <- FALSE
  on.exit(if (!complete) DBI::dbExecute(connection, paste0("DROP TABLE IF EXISTS ", table)), add = TRUE)
  block_number <- 0L
  processed_patients <- 0
  snapshotProgress("Reading Broad Consent patient blocks")
  last_id <- NULL
  counts <- integer()
  names(counts) <- character()
  repeat {
    predicate <- if (is.null(last_id)) "" else paste0(
      " AND pat_id::text > ", DBI::dbQuoteString(connection, last_id)
    )
    ids <- DBI::dbGetQuery(connection, paste0(
      "SELECT DISTINCT pat_id::text AS patient_id FROM ", patient_relation,
      " WHERE pat_id IS NOT NULL", predicate, " ORDER BY patient_id LIMIT ", as.integer(chunk_size)
    ))$patient_id
    if (!length(ids)) break
    block_number <- block_number + 1L
    snapshotProgress("Evaluating Broad Consent patient block ", block_number, ": ", length(ids), " patients")
    if (anyNA(normalizeBroadConsentReference(ids))) stop("Invalid Patient resource ID in source.")
    last_id <- tail(ids, 1L)
    values <- paste(DBI::dbQuoteString(connection, ids), collapse = ", ")
    ambiguous_ids <- DBI::dbGetQuery(connection, paste0(
      "SELECT patient_id FROM ", ambiguous_table, " WHERE patient_id IN (", values, ")"
    ))$patient_id
    source_rows <- DBI::dbGetQuery(connection, paste0(
      "SELECT DISTINCT cons_id, cons_datetime, cons_status, cons_patient_ref, ",
      "cons_provision_provision_code_system, cons_provision_provision_code_code, ",
      "cons_provision_provision_type, cons_provision_provision_period_start, ",
      "cons_provision_provision_period_end", root_select, " FROM ", consent_relation,
      " WHERE ", reference, " IN (", values, ")"
    ))
    encounter_reference <- broadConsentReferenceIdExpression(connection, "enc_patient_ref", resource_type = "Patient")
    encounter_rows <- DBI::dbGetQuery(connection, paste0(
      "SELECT DISTINCT enc_id, enc_patient_ref, enc_period_start, enc_period_end FROM ", encounter_relation,
      " WHERE ", encounter_reference, " IN (", values, ")"
    ))
    # Index each block once instead of scanning all rows again for every patient.
    source_indices <- split(seq_len(nrow(source_rows)), normalizeBroadConsentReference(source_rows$cons_patient_ref))
    encounter_indices <- split(seq_len(nrow(encounter_rows)), normalizeBroadConsentReference(encounter_rows$enc_patient_ref))
    intervals <- list()
    patient_reviews <- list()
    for (patient_id in ids) {
      provisions <- readBroadConsentProvisions(source_rows[source_indices[[patient_id]], , drop = FALSE])
      encounters <- encounter_rows[encounter_indices[[patient_id]], , drop = FALSE]
      encounters <- data.table::data.table(
        encounter_id = encounters$enc_id,
        start = etlutils::as.DateWithTimezone(encounters$enc_period_start),
        end = etlutils::as.DateWithTimezone(encounters$enc_period_end)
      )
      result <- calculateBroadConsentPatient(provisions, encounters, evaluation_date)
      if (patient_id %in% ambiguous_ids) {
        result$included <- FALSE
        result$reason <- "ambiguous_consent_patient"
        result$periods <- emptyBroadConsentPeriods()
        result$changes <- result$changes[0, ]
      }
      count <- counts[result$reason]
      counts[result$reason] <- if (is.na(count)) 1L else count + 1L
      if (isTRUE(review$details)) {
        patient_reviews[[length(patient_reviews) + 1L]] <- buildBroadConsentPatientReview(patient_id, provisions, result)
      }
      if (result$included) {
        periods <- data.table::copy(result$periods)
        periods$patient_id <- patient_id
        intervals[[length(intervals) + 1L]] <- periods[, c("patient_id", "start", "end"), with = FALSE]
      }
    }
    writeBroadConsentReviewBatch(review, patient_reviews)
    if (length(intervals)) DBI::dbAppendTable(connection, table_name, data.table::rbindlist(intervals))
    processed_patients <- processed_patients + length(ids)
    snapshotProgress(
      "Completed Broad Consent patient block ", block_number,
      "; patients processed=", processed_patients
    )
  }
  snapshotProgress("Indexing Broad Consent patient intervals")
  DBI::dbExecute(connection, paste0("CREATE INDEX ON ", table, " (patient_id, start, \"end\")"))
  DBI::dbExecute(connection, paste0("ANALYZE ", table))
  summary <- data.table::data.table(reason = names(counts), patients = unname(counts))
  finishBroadConsentReview(review, summary)
  complete <- TRUE
  list(table_name = table_name, summary = summary, evaluation_date = evaluation_date)
}

#' Review Broad Consent Without Creating a Snapshot
#'
#' Evaluates current Consent resources and Encounter periods from an activated
#' snapshot. Writes patient decisions, source provisions, effective changes and
#' final data intervals. Clinical resources are not scanned or copied.
#'
#' @param source_connection DBI connection to the source snapshot.
#' @param project_root Project root containing the local output directory.
#' @param source_schema Schema containing current-version source views.
#' @param chunk_size Maximum number of patients read per database batch.
#' @param report_dir New output directory. If `NULL`, creates a unique directory
#'   below `outputLocal/broad_consent_review`.
#' @param evaluation_date Explicit evaluation date, defaulting to the current
#'   date in Europe/Berlin captured once at the start of this invocation.
#'
#' @return The review directory, evaluation date and patient summary.
#' @export
reviewBroadConsentSnapshot <- function(
  source_connection, project_root = ".", source_schema = "db2dataprocessor_out",
  chunk_size = DEFAULT_SNAPSHOT_CHUNK_SIZE, report_dir = NULL, evaluation_date = etlutils::as.DateWithTimezone(Sys.time())
) {
  force(evaluation_date)
  chunk_size <- validateSnapshotChunkSize(chunk_size)
  if (is.null(report_dir)) {
    report_dir <- tempfile(
      pattern = paste0(format(Sys.time(), "%Y%m%d_%H%M%S"), "_"),
      tmpdir = file.path(project_root, "outputLocal", "broad_consent_review")
    )
  }
  source_name <- DBI::dbGetQuery(source_connection, "SELECT current_database() AS name")$name
  review <- newBroadConsentReview(report_dir, evaluation_date, source_name, details = TRUE)
  selection <- prepareBroadConsentSelection(
    source_connection, source_schema, evaluation_date, chunk_size, review
  )
  DBI::dbRemoveTable(source_connection, selection$table_name)
  list(directory = report_dir, evaluation_date = evaluation_date, summary = selection$summary)
}
