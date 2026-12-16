publish <- function(module_dirs, sources, output_context) {
  renderer <- new.env(parent = baseenv())
  sys.source(file.path(project, "R-Statistical_Reports", "inst", "extdata", "render-statistical-reports.R"), renderer)
  member_directory <- file.path("reports", "statistical_reports")
  directory <- file.path(module_dirs$global_dir, member_directory)
  files <- c("report.csv", renderer$statisticalFiles)
  reports <- stats::setNames(list(renderer$readStatisticalTables(directory, files)), ".")
  attr(reports[[1L]], "origin") <- paste0(basename(project), "_", output_context, ".zip")
  # The manual run owns this local directory. Only --local writes loose control tables.
  controls <- list.files(file.path(module_dirs$local_dir, "reports"), pattern = "[.]html$", full.names = TRUE)
  prefixes <- c(
    "patient_table",
    "encounter_table",
    "pids_per_ward_table",
    "FHIR_table_with_ward_name_and_record_id",
    "patient_fe_table",
    "fall_fe_table",
    "medikationsanalyse_fe_table",
    "mrp_dokumentation_validierung_fe_table",
    "retrolektive_mrpbewertung_fe_table",
    "consent_table",
    "frontend_table",
    "frontend_summary_data",
    "frontend_summary_data_ward_stay_defined",
    "frontend_summary_data_only_first_ward_stay_and_meda"
  )
  controls <- controls[vapply(basename(controls), function(name) any(startsWith(name, paste0(prefixes, "_"))), logical(1))]
  if (length(controls)) archiveManualOutputs(controls, module_dirs, basename(project), output_context)
  publishManualCsvOutput(
    module_dirs, basename(project), output_context, member_directory, file.path(directory, files),
    render_html = function(path) renderer$writeStatisticalHtml(reports, path)
  )
}
