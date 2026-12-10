readBatchAnalyses <- function(config_path, submodule_dirs) {
  config <- RcppTOML::parseToml(config_path)
  analyses <- config$analyses
  available <- gsub("_", "-", tolower(basename(submodule_dirs)), fixed = TRUE)
  if (
    any(!names(config) %in% c("analyses", "sources")) || !is.character(analyses) ||
    !length(analyses) || anyNA(analyses) || anyDuplicated(analyses) ||
    any(!analyses %in% available)
  ) {
    stop("Batch TOML must list distinct manual submodules in analyses.", call. = FALSE)
  }
  sources <- config$sources
  allowed <- c("DB_NAME", "DB_HOST", "DB_PORT", "DB_DATAPROCESSOR_USER", "DB_DATAPROCESSOR_PASSWORD")
  if (!is.null(sources)) {
    if (!is.list(sources) || any(!names(sources) %in% c("regular", "broad_consent"))) {
      stop("Batch sources must be regular or broad_consent.", call. = FALSE)
    }
    for (source in sources) {
      if (!is.list(source) || any(!names(source) %in% allowed) || any(!vapply(names(source), function(parameter) {
        value <- source[[parameter]]
        length(value) == 1L && !is.na(value) &&
          (is.character(value) || (parameter == "DB_PORT" && is.numeric(value)))
      }, logical(1)))) stop("Invalid batch database configuration.", call. = FALSE)
    }
  }
  analyses
}

runAnalysisBatch <- function(
  script_path,
  args = character(),
  config_path = file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml")
) {
  analyses <- readBatchAnalyses(config_path, list.dirs(DATAPROCESSOR_MANUAL_START_PATH, recursive = FALSE))
  batch_sources <- RcppTOML::parseToml(config_path)$sources
  cli_broad <- getManualStartDatabaseName(args, "broad-consent-db-name")
  parameters <- c(regular = "db-name", broad_consent = "broad-consent-db-name")
  for (source in names(parameters)) {
    name <- batch_sources[[source]]$DB_NAME
    if (
      is.null(getManualStartDatabaseName(args, parameters[[source]])) &&
      !is.null(name) && nzchar(trimws(name))
    ) {
      args <- c(args, paste0(parameters[[source]], "=", name))
    }
  }
  regular_args <- args[!startsWith(args, "broad-consent-db-name=")]
  commands <- list()
  accepts_broad <- FALSE
  for (analysis in analyses) {
    project <- getCalledManualStartSubmoduleDirs(analysis)
    hooks <- loadManualSubmodule(project)
    if (isTRUE(hooks$separate_sources)) {
      commands <- c(commands, manualSourceCommands(project, c(analysis, args), include_configured = TRUE))
      accepts_broad <- TRUE
    } else {
      joint_sources <- analysis == "cohort-description"
      if (joint_sources && is.null(cli_broad) && length(args) != length(regular_args)) {
        config <- readBatchModuleDatabase(project)
        joint_sources <- "broad_consent" %in% names(config$sources)
      }
      commands[[analysis]] <- c(analysis, if (joint_sources) args else regular_args)
      accepts_broad <- accepts_broad || joint_sources
    }
  }
  if (!is.null(cli_broad) && !accepts_broad) {
    stop("broad-consent-db-name requires an analysis using the Broad Consent source.", call. = FALSE)
  }
  # Pass the file path to workers so credentials stay out of command-line arguments.
  for (job in names(commands)) attr(commands[[job]], "batch_config_path") <- normalizePath(config_path)
  runManualAnalyses(script_path, commands)
}

readBatchModuleDatabase <- function(project) {
  config_file <- file.path(project, DATAPROCESSOR_PROJECT_DATABASE_CONFIG)
  # Workers validate the TOML independently so a bad file cannot stop other batch analyses.
  if (file.exists(config_file)) tryCatch(RcppTOML::parseToml(config_file), error = function(e) NULL)
}

# Each source gets its own worker, status, staging directory and publication.
manualSourceCommands <- function(project, args, include_configured = FALSE) {
  analysis <- gsub("_", "-", tolower(basename(project)), fixed = TRUE)
  config <- readBatchModuleDatabase(project)
  named <- !is.null(config$sources)
  broad <- getManualStartDatabaseName(args, "broad-consent-db-name")
  regular <- getManualStartDatabaseName(args)
  if (!named && is.null(broad)) {
    return(stats::setNames(list(args), analysis))
  }
  overrides <- list(regular = regular, broad_consent = broad)
  sources <- names(overrides)[!vapply(overrides, is.null, logical(1))]
  sections <- if (is.list(config$sources)) config$sources else list()
  if (include_configured && !named && !is.null(config$DB_NAME)) sections <- list(regular = config)
  configured <- lapply(sections, function(section) {
    if (!is.list(section)) return(NA_character_)
    value <- section[["DB_NAME"]]
    if (is.null(value)) return("")
    if (!is.character(value) || length(value) != 1L) return(NA_character_)
    trimws(value)
  })
  explicit <- sub("^database-source=", "", args[startsWith(args, "database-source=")])
  if (length(explicit)) {
    if (length(explicit) == 1L && explicit %in% names(configured) && is.null(regular) && is.null(broad)) {
      database <- configured[[explicit]]
      if (!is.na(database) && nzchar(database)) attr(args, "requested_database") <- database
    }
    return(stats::setNames(list(args), analysis))
  }
  if (!length(sources) || include_configured) {
    configured_sources <- intersect(names(overrides), names(configured))
    sources <- union(sources, configured_sources[vapply(configured[configured_sources], function(name) is.na(name) || nzchar(name), logical(1))])
    if (!length(sources)) return(stats::setNames(list(args), analysis))
  }
  effective <- lapply(sources, function(source) {
    if (!is.null(overrides[[source]])) overrides[[source]] else configured[[source]]
  })
  names(effective) <- sources
  same_snapshot <- length(sources) == 2L && !is.na(effective[[1L]]) && identical(effective[[1L]], effective[[2L]])
  shared <- args[!grepl("^(db-name|broad-consent-db-name)=", args)]
  commands <- list()
  for (source in sources) {
    override <- overrides[[source]]
    selector <- if (named) paste0("database-source=", source)
    job <- paste(analysis, gsub("_", "-", source), sep = "-")
    commands[[job]] <- c(shared, selector, if (!is.null(override)) paste0("db-name=", override))
    if (include_configured) attr(commands[[job]], "batch_source") <- source
    if (!is.null(effective[[source]]) && !is.na(effective[[source]]) && is.null(override)) {
      attr(commands[[job]], "requested_database") <- effective[[source]]
    }
    if (!is.null(sections[[source]]) && (!is.list(sections[[source]]) || is.na(effective[[source]]))) {
      attr(commands[[job]], "configuration_error") <- paste("Invalid source configuration for", source)
    } else if (source == "broad_consent" && same_snapshot) {
      attr(commands[[job]], "configuration_error") <- "Separate source reports require distinct snapshot names."
    }
  }
  commands
}

# Single invocations and the release batch use the same isolation and publication.
runManualAnalyses <- function(script_path, commands) {
  started <- as.POSIXct(floor(as.numeric(Sys.time())), origin = "1970-01-01", tz = "UTC")
  # Load the configured retention limit before rotating any result directories.
  init()
  module_dirs <- etlutils::createDIRS("dataprocessor", manual_output = TRUE)
  local_dir <- file.path(module_dirs$local_dir, ".work")
  global_dir <- module_dirs$global_dir
  dir.create(local_dir, recursive = TRUE)
  failed <- vapply(names(commands), function(analysis) {
    analysis_started <- Sys.time()
    message("Data Processor batch: ", analysis)
    job_dir <- file.path(local_dir, analysis)
    dir.create(job_dir)
    log_path <- file.path(job_dir, "console.log")
    status <- tryCatch(
      runBatchAnalysis(
        script_path, commands[[analysis]], analysis, started, analysis_started,
        log_path
      ),
      error = function(error) {
        cat(conditionMessage(error), "\n", file = log_path, append = TRUE)
        NA_integer_
      }
    )
    failure <- if (is.na(status)) {
      "start_failed"
    } else if (status != 0L) {
      "analysis_failed"
    } else {
      publishBatchArchives(job_dir, global_dir)
    }
    local_failure <- publishBatchLocalFiles(job_dir, module_dirs$local_dir, analysis)
    if (!is.null(local_failure)) {
      if (is.null(failure)) failure <- local_failure
      warning(
        "Some local files for ", analysis, " remain in ", normalizePath(job_dir, mustWork = TRUE),
        call. = FALSE
      )
    }
    if (is.null(failure)) {
      unlink(job_dir, recursive = TRUE)
      return(FALSE)
    }
    message("Data Processor batch: ", analysis, " failed (", failure, ").")
    project <- getCalledManualStartSubmoduleDirs(commands[[analysis]])
    analysis_id <- gsub("_", "-", tolower(basename(project)), fixed = TRUE)
    name <- if (identical(analysis, analysis_id)) basename(project) else analysis
    context <- paste(
      format(started, "%Y-%m-%d_%H-%M-%S", tz = etlutils::GLOBAL_TIMEZONE),
      paste0("toolchain-", etlutils::getReleaseVersion()),
      sep = "_"
    )
    summary <- manualRunSummary(name, analysis_started, "failed", status, failure, file.path(job_dir, "steps.csv"))
    requested <- c(
      getManualStartDatabaseName(commands[[analysis]]), getManualStartDatabaseName(commands[[analysis]], "broad-consent-db-name"),
      attr(commands[[analysis]], "requested_database")
    )
    if (length(requested)) summary[, requested_database := paste(requested, collapse = ", ")]
    tryCatch(writeCheckedManualZip(
      file.path(global_dir, paste0(name, "_", context, ".zip")),
      job_dir, character(),
      flatten = TRUE,
      summary = summary
    ), error = function(error) warning(conditionMessage(error), call. = FALSE))
    TRUE
  }, logical(1))
  if (!length(list.files(local_dir))) unlink(local_dir, recursive = TRUE)
  as.integer(any(failed))
}

runBatchAnalysis <- function(script_path, args, analysis, started, analysis_started, log_path) {
  configuration_error <- attr(args, "configuration_error")
  if (!is.null(configuration_error)) stop(configuration_error, call. = FALSE)
  suppressWarnings(system2(
    file.path(R.home("bin"), "Rscript"), shQuote(c(script_path, args)),
    stdout = log_path, stderr = log_path,
    env = c(
      paste0("INTERPOLAR_DATAPROCESSOR_BATCH_CONFIG=", shQuote(
        if (is.null(attr(args, "batch_config_path"))) "" else attr(args, "batch_config_path")
      )),
      paste0(
        "INTERPOLAR_DATAPROCESSOR_BATCH_SOURCE=",
        if (is.null(attr(args, "batch_source"))) "regular" else attr(args, "batch_source")
      ),
      paste0("INTERPOLAR_DATAPROCESSOR_BATCH_JOB=", shQuote(analysis)),
      paste0("INTERPOLAR_DATAPROCESSOR_RUN_TIME=", sprintf("%.0f", as.numeric(started))),
      paste0("INTERPOLAR_DATAPROCESSOR_ANALYSIS_START=", sprintf("%.6f", as.numeric(analysis_started)))
    )
  ))
}

publishBatchArchives <- function(job_dir, destination) {
  archives <- list.files(file.path(job_dir, "staging"), pattern = "[.]zip$", full.names = TRUE)
  if (!length(archives)) return("missing_archive")
  targets <- file.path(destination, basename(archives))
  if (any(file.exists(targets))) return("publish_failed")
  temporary_zip <- vapply(archives, function(path) {
    tempfile(".batch-", tmpdir = destination, fileext = ".zip")
  }, character(1))
  on.exit(unlink(temporary_zip), add = TRUE)
  copied <- vapply(seq_along(archives), function(index) {
    file.copy(archives[index], temporary_zip[index])
  }, logical(1))
  if (!all(copied)) return("publish_failed")
  published <- file.rename(temporary_zip, targets)
  if (!all(published)) {
    unlink(targets[published])
    return("publish_failed")
  }
  NULL
}

publishBatchLocalFiles <- function(job_dir, local_dir, analysis) {
  work_local <- file.path(job_dir, "local")
  files <- list.files(work_local, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  failure <- NULL
  for (file in files) {
    target <- file.path(local_dir, file)
    if (startsWith(file, "log/") || file.exists(target)) {
      target <- file.path(dirname(target), paste0(analysis, "-", basename(target)))
    }
    dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
    if (file.exists(target) || !file.rename(file.path(work_local, file), target)) {
      if (!startsWith(file, "log/")) failure <- "local_publish_failed"
      else if (is.null(failure)) failure <- "log_publish_failed"
      warning("Could not move local batch output: ", file, call. = FALSE)
    }
  }
  path <- file.path(job_dir, "console.log")
  target <- file.path(local_dir, "log", paste0(analysis, "-console.log"))
  if (file.exists(path) && (file.exists(target) || !file.rename(path, target)) && is.null(failure)) {
    failure <- "log_publish_failed"
  }
  failure
}
