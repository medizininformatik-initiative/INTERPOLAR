# A manual submodule can opt into a grouped command and custom publication.
loadManualSubmodule <- function(project) {
  if (!length(project)) return(NULL)
  entry <- file.path(project, "manual", "Run.R")
  if (!file.exists(entry)) return(NULL)
  hooks <- new.env(parent = environment(loadManualSubmodule))
  hooks$project <- normalizePath(project, mustWork = TRUE)
  sys.source(entry, hooks)
  hooks
}

processDataCommandLine <- function(
  script_path,
  args = commandArgs(trailingOnly = TRUE)
) {
  if ("batch" %in% args) {
    if (!identical(args, "batch")) stop("Usage: StartDataProcessor.R batch", call. = FALSE)
    return(runAnalysisBatch(script_path))
  }
  project <- validateManualStartInvocation(args, list.dirs(DATAPROCESSOR_MANUAL_START_PATH, recursive = FALSE))
  if (length(project) && !nzchar(Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_JOB"))) {
    analysis <- gsub("_", "-", tolower(basename(project)), fixed = TRUE)
    return(runManualAnalyses(script_path, setNames(list(args), analysis)))
  }
  hooks <- loadManualSubmodule(project)
  if (is.function(hooks$run)) return(hooks$run(script_path, args))
  processData(command_line_args = args)
}

runManualSources <- function(script_path, args, sources, publish) {
  # Validate the selected connections before any worker can write results.
  database <- measureManualPhase("prepare", {
    config <- init()
    tryCatch(
      configureManualStartDatabase(config, args),
      finally = etlutils::dbCloseAllConnections()
    )
  })
  configured <- attr(database, "sources")[sources]
  output_context <- buildManualOutputContext(
    vapply(configured, "[[", character(1), "DB_NAME"),
    attr(database, "content_types")[sources], etlutils::getReleaseVersion(), manualRunTime()
  )
  run_dirs <- etlutils::createDIRS("dataprocessor")
  run_dir <- normalizePath(run_dirs$local_dir, mustWork = TRUE)
  for (source in sources) {
    message("Manual submodule: starting ", source, " in a fresh R process.")
    status <- runDataProcessorWorker(script_path, c(args, paste0("database-source=", source)), run_dir)
    if (status != 0L) {
      message("Manual submodule: ", source, " failed with exit code ", status, ".")
      return(status)
    }
  }
  publish(run_dirs, sources, output_context)
  0L
}

runDataProcessorWorker <- function(script_path, args, run_dir) {
  system2(
    file.path(R.home("bin"), "Rscript"), shQuote(c(script_path, args)),
    env = paste0("INTERPOLAR_DATAPROCESSOR_RUN_DIR=", shQuote(run_dir))
  )
}
