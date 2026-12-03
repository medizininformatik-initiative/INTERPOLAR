# Archive the completed cohort reports together, keeping manifest paths relative to each source.
archiveCohortManualOutput <- function(module_dirs, sources, output_context) {
  member_directory <- file.path("reports", "cohort_description")
  cohort_dir <- file.path(module_dirs$global_dir, member_directory)
  source_dirs <- file.path(cohort_dir, sources)
  for (directory in source_dirs) {
    metrics <- file.path(directory, "cohort_run_metrics.csv")
    if (!file.exists(metrics) || !identical(data.table::fread(metrics, select = "status")$status, "completed")) {
      stop("Cannot archive an incomplete cohort source: ", basename(directory), call. = FALSE)
    }
  }
  files <- c(file.path(cohort_dir, "README.md"), list.files(source_dirs, full.names = TRUE))
  archiveManualOutputs(
    files, module_dirs, paste0("Cohort_Description_", if (length(sources) > 1L) "both" else sources),
    output_context, member_directory
  )
}
