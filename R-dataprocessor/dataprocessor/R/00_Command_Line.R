# Run the full cohort command with fresh R heaps and reuse the existing
# single-source command in each worker.
processDataCommandLine <- function(
  script_path,
  args = commandArgs(trailingOnly = TRUE)
) {
  project <- validateManualStartInvocation(args, list.dirs(DATAPROCESSOR_MANUAL_START_PATH, recursive = FALSE))
  if (
    !identical(basename(project), "Cohort_Description") ||
    any(startsWith(args, "database-source="))
  ) {
    return(processData(command_line_args = args))
  }

  config_path <- file.path(project, DATAPROCESSOR_PROJECT_DATABASE_CONFIG)
  sources <- if (file.exists(config_path)) names(RcppTOML::parseToml(config_path)$sources) else NULL
  if (!setequal(sources, c("regular", "broad_consent"))) {
    return(processData(command_line_args = args))
  }

  # Validate both connections before any worker can write results.
  config <- init()
  database <- tryCatch(
    configureManualStartDatabase(config, args),
    finally = etlutils::dbCloseAllConnections()
  )
  sources <- c("regular", "broad_consent")
  configured <- attr(database, "sources")[sources]
  output_context <- buildManualOutputContext(
    vapply(configured, "[[", character(1), "DB_NAME"),
    attr(database, "content_types")[sources], etlutils::getReleaseVersion(), Sys.time()
  )
  run_dirs <- etlutils::createDIRS("dataprocessor")
  run_dir <- normalizePath(run_dirs$local_dir, mustWork = TRUE)
  for (source in sources) {
    message("Cohort Description: starting ", source, " in a fresh R process.")
    status <- runDataProcessorWorker(script_path, c(args, paste0("database-source=", source)), run_dir)
    if (status != 0L) {
      message("Cohort Description: ", source, " failed with exit code ", status, ".")
      return(status)
    }
  }
  archiveCohortManualOutput(run_dirs, sources, output_context)
  0L
}

runDataProcessorWorker <- function(script_path, args, run_dir) {
  system2(
    file.path(R.home("bin"), "Rscript"), shQuote(c(script_path, args)),
    env = paste0("INTERPOLAR_DATAPROCESSOR_RUN_DIR=", shQuote(run_dir))
  )
}
