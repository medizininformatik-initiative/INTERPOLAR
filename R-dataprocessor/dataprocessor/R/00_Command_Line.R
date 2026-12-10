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
    batch_args <- args[args != "batch"]
    if (sum(args == "batch") != 1L || any(!grepl("^(db-name|broad-consent-db-name)($|=)", batch_args))) {
      stop("Usage: StartDataProcessor.R batch [db-name=<database>] [broad-consent-db-name=<database>]", call. = FALSE)
    }
    return(runAnalysisBatch(script_path, args = batch_args))
  }
  project <- validateManualStartInvocation(args, list.dirs(DATAPROCESSOR_MANUAL_START_PATH, recursive = FALSE))
  if (length(project) && !nzchar(Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_JOB"))) {
    analysis <- gsub("_", "-", tolower(basename(project)), fixed = TRUE)
    hooks <- loadManualSubmodule(project)
    commands <- if (isTRUE(hooks$separate_sources)) manualSourceCommands(project, args) else setNames(list(args), analysis)
    return(runManualAnalyses(script_path, commands))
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
    worker_args <- args[!grepl("^(db-name|broad-consent-db-name)=", args)]
    if (length(worker_args) != length(args)) {
      worker_args <- c(worker_args, paste0("db-name=", configured[[source]]$DB_NAME))
    }
    status <- runDataProcessorWorker(script_path, c(worker_args, paste0("database-source=", source)), run_dir)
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
