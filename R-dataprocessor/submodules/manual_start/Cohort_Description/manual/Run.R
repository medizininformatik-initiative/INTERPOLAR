run <- function(script_path, args) {
  if (any(startsWith(args, "database-source="))) {
    return(processData(command_line_args = args))
  }
  config_path <- file.path(project, DATAPROCESSOR_PROJECT_DATABASE_CONFIG)
  configured <- if (file.exists(config_path)) names(RcppTOML::parseToml(config_path)$sources) else NULL
  sources <- c("regular", "broad_consent")
  if (!setequal(configured, sources)) return(processData(command_line_args = args))
  runManualSources(script_path, args, sources, publish)
}

# Publish the completed sources together, with manifest paths relative to each source.
publish <- function(module_dirs, sources, output_context) {
  member_directory <- file.path("reports", "cohort_description")
  cohort_dir <- file.path(module_dirs$global_dir, member_directory)
  source_dirs <- file.path(cohort_dir, sources)
  for (source in sources) {
    metrics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", source, "cohort_run_metrics.csv")
    if (!file.exists(metrics) || !identical(data.table::fread(metrics, select = "status")$status, "completed")) {
      stop("Cannot archive an incomplete cohort source: ", source, call. = FALSE)
    }
  }

  renderer <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Cohort_Description", "inst", "extdata", "render-cohort-html.R"), renderer)
  cohort <- renderer$readCohortTables(source_dirs)
  publishManualCsvOutput(
    module_dirs, basename(project), output_context, member_directory, cohort$members,
    render_html = function(path) renderer$writeCohortHTML(cohort$views, output_context, path),
    obsolete_files = file.path(cohort_dir, "Kohortenbeschreibung.txt")
  )
}
