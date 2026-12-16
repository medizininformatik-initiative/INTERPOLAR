# Dedicated local process: do not initialize module logging for sensitive results.
source("R-cdstoolchain/Snapshot_Pseudonymization_Cli.R", local = TRUE)
arguments <- readSnapshotPseudonymizationArguments(defaults = list())
stopOnMissingSnapshotPseudonymizationArguments(
  arguments, c("source_db", "pseudonym_db"),
  "./ip-snapshot.sh depseudonymize snap01_20260915 snap01_20260915_pseud"
)
local_dir <- etlutils::getModuleDirNames("snapshot_depseudonymization")$local_dir
input <- file.path(local_dir, "queries.csv")
requests <- tryCatch(
  utils::read.table(
    input,
    header = TRUE, sep = ";", colClasses = "character",
    quote = '"', comment.char = "", fill = FALSE, row.names = NULL,
    check.names = FALSE, strip.white = TRUE, na.strings = character(), fileEncoding = "UTF-8-BOM"
  ),
  error = function(e) stop("Cannot read queries.csv. Expected table;column;pseudonym.", call. = FALSE)
)
config <- etlutils::readTomlAsNamedList(arguments$path_to_dataprocessor_config_toml)
connection <- connectSnapshotPseudonymizationDatabase(
  arguments, readSnapshotPseudonymizationDbConfig(arguments), arguments$source_db,
  "source_db_user", "source_db_password"
)
pseudonym_connection <- NULL
tryCatch(
  {
    pseudonym_connection <- connectSnapshotPseudonymizationDatabase(
      arguments, readSnapshotPseudonymizationDbConfig(arguments), arguments$pseudonym_db,
      "source_db_user", "source_db_password"
    )
    result <- pseudonym::depseudonymizeSnapshotValues(
      source_connection = connection, pseudonym_connection = pseudonym_connection,
      requests = requests, project_root = arguments$project_root,
      source_schema = arguments$source_schema,
      encounter_identifier_system = config$MEDICAL_CASE_ID_ENCOUNTER_FHIR_IDENTIFIER_SYSTEM
    )
    Sys.umask("0077")
    output <- tempfile(paste0("results_", arguments$source_db, "_"), tmpdir = local_dir, fileext = ".csv")
    if ("case_status" %in% names(result$results)) result$results$case_folder <- NA_character_
    if (length(result$cases)) {
      indices <- as.integer(names(result$cases))
      hashes <- requests$pseudonym[indices]
      if (!all(grepl("^[0-9a-f]{1,64}$", hashes))) stop("Invalid encounter hash for case directory.")
      folders <- make.unique(hashes, sep = "_")
      result$results$case_folder <- folders[match(result$results$request, indices)]
      case_dir <- file.path(local_dir, sub("^results_", "cases_", tools::file_path_sans_ext(basename(output))))
      if (!dir.create(case_dir, mode = "0700")) stop("Cannot create local case directory.")
      for (index in seq_along(result$cases)) {
        folder <- file.path(case_dir, folders[index])
        if (!dir.create(folder, mode = "0700")) stop("Cannot create local request directory.")
        tables <- result$cases[[index]]
        for (base in names(tables)) {
          data.table::fwrite(tables[[base]], file.path(folder, paste0(base, ".csv")), sep = ";")
        }
      }
      cat("Local cases:", case_dir, "\n")
    }
    if (nrow(result$missing_ids)) {
      log_path <- file.path(local_dir, sub("^results_", "missing_ids_", basename(output)))
      data.table::fwrite(result$missing_ids, log_path, sep = ";")
      cat("Skipped request/ID pairs:", nrow(result$missing_ids), "\nLocal missing IDs:", log_path, "\n")
    }
    data.table::fwrite(result$results, output, sep = ";")
    cat(
      "Requests:", nrow(requests), "\nLocal results:", output,
      "\nSource release:", result$release_version, "\nPackage:", result$package_version,
      "\n", result$compatibility, "\n"
    )
  },
  finally = {
    if (!is.null(pseudonym_connection)) DBI::dbDisconnect(pseudonym_connection)
    DBI::dbDisconnect(connection)
  }
)
