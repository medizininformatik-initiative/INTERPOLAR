run <- function(script_path, args) {
  # Source workers inherit the absolute workbook path selected by their parent.
  inherited <- Sys.getenv("INTERPOLAR_COHORT_WORKBOOK", unset = NA_character_)
  if (is.na(inherited) || !any(startsWith(args, "database-source="))) {
    assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
    sys.source(file.path(assets, "select-cohort-template.R"), envir = environment())
    workbook <- normalizePath(selectCohortTemplate(file.path(assets, "viewer")), mustWork = TRUE)
    Sys.setenv(INTERPOLAR_COHORT_WORKBOOK = workbook)
    on.exit(if (is.na(inherited)) Sys.unsetenv("INTERPOLAR_COHORT_WORKBOOK") else Sys.setenv(INTERPOLAR_COHORT_WORKBOOK = inherited))
  }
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
  assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
  sys.source(file.path(assets, "render-cohort-html.R"), renderer)
  cohort <- renderer$readCohortTables(source_dirs)
  rules <- renderer$loadCohortRules(assets)
  rule_path <- file.path(cohort_dir, "count_rules.json")
  jsonlite::write_json(rules, rule_path, auto_unbox = TRUE)
  publishManualCsvOutput(
    module_dirs, basename(project), output_context, member_directory, c(cohort$members, rule_path),
    render_html = function(path) renderer$writeCohortHTML(cohort$views, output_context, path, rules = rules),
    obsolete_files = file.path(cohort_dir, "Kohortenbeschreibung.txt")
  )
}
