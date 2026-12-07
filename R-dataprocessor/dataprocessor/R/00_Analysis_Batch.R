readBatchAnalyses <- function(config_path, submodule_dirs) {
  config <- RcppTOML::parseToml(config_path)
  analyses <- config$analyses
  available <- gsub("_", "-", tolower(basename(submodule_dirs)), fixed = TRUE)
  if (
    !identical(names(config), "analyses") || !is.character(analyses) ||
    !length(analyses) || anyNA(analyses) || anyDuplicated(analyses) ||
    any(!analyses %in% available)
  ) {
    stop("Batch TOML must list distinct manual submodules in analyses.", call. = FALSE)
  }
  analyses
}

runAnalysisBatch <- function(
  script_path,
  config_path = file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml")
) {
  analyses <- readBatchAnalyses(config_path, list.dirs(DATAPROCESSOR_MANUAL_START_PATH, recursive = FALSE))
  started <- Sys.time()
  module_dirs <- etlutils::createDIRS("dataprocessor")
  local_dir <- file.path(module_dirs$local_dir, ".work")
  global_dir <- file.path(module_dirs$global_dir, "reports")
  dir.create(local_dir, recursive = TRUE)
  failures <- lapply(analyses, function(analysis) {
    message("Data Processor batch: ", analysis)
    job_dir <- file.path(local_dir, analysis)
    dir.create(job_dir)
    status <- tryCatch(
      runBatchAnalysis(script_path, analysis, started, file.path(job_dir, "console.log")),
      error = function(error) {
        writeLines(conditionMessage(error), file.path(job_dir, "launch-error.log"))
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
    local_published <- publishBatchLocalFiles(job_dir, module_dirs$local_dir, analysis)
    if (is.null(failure)) {
      if (local_published) unlink(job_dir, recursive = TRUE)
      return(NULL)
    }
    message("Data Processor batch: ", analysis, " failed (", failure, ").")
    data.table::data.table(analysis = analysis, error = failure, exit_code = status)
  })
  failures <- data.table::rbindlist(failures)
  if (!length(list.files(local_dir))) unlink(local_dir, recursive = TRUE)
  if (!nrow(failures)) return(0L)

  data.table::fwrite(failures, file.path(global_dir, "batch_errors.csv"), na = "")
  1L
}

runBatchAnalysis <- function(script_path, analysis, started, log_path) {
  suppressWarnings(system2(
    file.path(R.home("bin"), "Rscript"), shQuote(c(script_path, analysis)),
    stdout = log_path, stderr = log_path,
    env = c(
      paste0("INTERPOLAR_DATAPROCESSOR_BATCH_JOB=", shQuote(analysis)),
      paste0("INTERPOLAR_DATAPROCESSOR_RUN_TIME=", format(as.numeric(started), scientific = FALSE))
    )
  ))
}

publishBatchArchives <- function(job_dir, destination) {
  reports <- file.path(job_dir, "staging", "reports")
  archives <- list.files(reports, pattern = "[.]zip$", full.names = TRUE)
  if (!length(archives)) return("missing_archive")
  targets <- file.path(destination, basename(archives))
  if (any(file.exists(targets))) return("publish_failed")
  temporary_dir <- tempfile(".batch-", tmpdir = destination)
  on.exit(unlink(temporary_dir, recursive = TRUE), add = TRUE)
  if (!dir.create(temporary_dir) || !all(file.copy(archives, temporary_dir))) {
    return("publish_failed")
  }
  published <- file.rename(file.path(temporary_dir, basename(archives)), targets)
  if (!all(published)) {
    unlink(targets[published])
    return("publish_failed")
  }
  NULL
}

publishBatchLocalFiles <- function(job_dir, local_dir, analysis) {
  work_local <- file.path(job_dir, "local")
  files <- list.files(work_local, recursive = TRUE, all.files = TRUE, no.. = TRUE)
  moved <- TRUE
  for (file in files) {
    target <- file.path(local_dir, file)
    if (startsWith(file, "log/") || file.exists(target)) {
      target <- file.path(dirname(target), paste0(analysis, "-", basename(target)))
    }
    dir.create(dirname(target), recursive = TRUE, showWarnings = FALSE)
    if (file.exists(target) || !file.rename(file.path(work_local, file), target)) {
      moved <- FALSE
      warning("Could not move local batch output: ", file, call. = FALSE)
    }
  }
  for (file in c("console.log", "launch-error.log")) {
    path <- file.path(job_dir, file)
    target <- file.path(local_dir, "log", paste0(analysis, "-", file))
    if (file.exists(path) && (file.exists(target) || !file.rename(path, target))) moved <- FALSE
  }
  moved
}
