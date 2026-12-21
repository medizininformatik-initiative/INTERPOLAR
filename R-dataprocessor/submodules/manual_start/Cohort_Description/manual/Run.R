run <- function(script_path, args) {
  # Source workers inherit the absolute workbook path selected by their parent.
  inherited <- Sys.getenv("INTERPOLAR_COHORT_WORKBOOK", unset = NA_character_)
  if (is.na(inherited) || !any(startsWith(args, "database-source="))) {
    assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
    sys.source(file.path(assets, "select-cohort-template.R"), envir = environment())
    workbook <- normalizePath(selectCohortTemplate(assets), mustWork = TRUE)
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

# Only fixed filenames and the published directory layout belong in the global README.
cohortSourceDescription <- function(source, diagnostic_dir) {
  files <- c(
    "overlapping_hospital_cases.csv" = "Zeitliche Überschneidungen von Krankenhausfällen und Ausschlussgründe",
    "unlinked_station_contacts.csv" = "Stationskontakte ohne zugehörigen Encounter",
    "ambiguous_first_medas.csv" = "Mehrere mögliche erste Medikationsanalysen",
    "unavailable_hospital_cases.csv" = "Fehlende oder uneindeutige Zuordnung zum Krankenhausfall",
    "unavailable_patients.csv" = "Krankenhausfälle ohne Patientendatensatz"
  )
  available <- files[file.exists(file.path(diagnostic_dir, names(files)))]
  paste(c(
    "enthält die Übersicht der Qualitätsprüfungen in cohort_quality.csv.",
    "  Weitere Hinweise für das DIZ stehen im lokalen Diagnoseordner desselben Laufs.",
    paste0("  outputLocal/dataprocessor/diagnostics/cohort_description/", source, "/"),
    if (length(available)) paste0("  - ", names(available), " – ", available),
    "  Die Diagnosedateien können Patienten- und Fall-IDs enthalten. Bitte nur am Standort verwenden."
  ), collapse = "\n")
}

# Local tables are rendered before the archive adds README and run_summary.
# Verify the same cohort files as the ZIP reader without leaving a partial manifest.
localCohortTables <- function(renderer, run, context, members) {
  checksum <- file.path(run$archive, "SHA256SUMS")
  if (file.exists(checksum)) stop("Reserved archive member: SHA256SUMS", call. = FALSE)
  on.exit(unlink(checksum))
  writeManualChecksums(members, substring(members, nchar(run$archive) + 2L), checksum)
  delivery <- renderer$cohortDelivery(run$archive, run, context)
  renderer$singleCohortTables(run, context, delivery)
}

# Publish the completed sources together, with manifest paths relative to each source.
publish <- function(module_dirs, sources, output_context) {
  member_directory <- file.path("reports", "cohort_description")
  cohort_dir <- file.path(module_dirs$global_dir, member_directory)
  source_dirs <- file.path(cohort_dir, sources)
  descriptions <- vapply(sources, function(source) {
    diagnostic_dir <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", source)
    metrics <- file.path(diagnostic_dir, "cohort_run_metrics.csv")
    if (!file.exists(metrics) || !identical(data.table::fread(metrics, select = "status")$status, "completed")) {
      stop("Cannot archive an incomplete cohort source: ", source, call. = FALSE)
    }
    cohortSourceDescription(source, diagnostic_dir)
  }, character(1))

  renderer <- new.env(parent = baseenv())
  assets <- file.path(project, "R-Cohort_Description", "inst", "extdata")
  sys.source(file.path(assets, "render-cohort-html.R"), renderer)
  rules <- renderer$loadCohortRules(assets)
  cohort <- renderer$readCohortTables(source_dirs, rules = rules)
  rule_path <- file.path(cohort_dir, "count_rules.json")
  jsonlite::write_json(rules, rule_path, auto_unbox = TRUE)
  context <- renderer$loadCohortAggregation(assets, renderer)
  run <- data.frame(archive = cohort_dir, path = output_context, group = ".")
  members <- c(cohort$members, rule_path)
  tables <- localCohortTables(renderer, run, context, members)
  html <- publishManualCsvOutput(
    module_dirs, basename(project), output_context, member_directory, members,
    render_html = function(path) renderer$writeCohortHTML(cohort$views, output_context, path,
      rules = rules, tables = tables, context = context, exclusions = cohort$exclusions
    ),
    obsolete_files = file.path(cohort_dir, "Kohortenbeschreibung.txt"),
    descriptions = stats::setNames(descriptions, paste0(sources, "/"))
  )
  renderer$writeSingleCohortWorkbook(tables, html)
  invisible(html)
}
