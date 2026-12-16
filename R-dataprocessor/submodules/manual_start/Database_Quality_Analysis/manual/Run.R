separate_sources <- TRUE

publish <- function(module_dirs, sources, output_context) {
  member_directory <- file.path("reports", basename(project))
  global_root <- file.path(module_dirs$global_dir, member_directory)
  local_root <- file.path(module_dirs$local_dir, member_directory)
  workbook <- list.files(global_root, pattern = "[.]xlsx$", full.names = TRUE)
  if (length(workbook) != 1L || !dir.exists(file.path(global_root, "Value_Summary"))) {
    stop("Incomplete DQA output.", call. = FALSE)
  }
  workbook_name <- paste0("Count_Summary_", manualOutputSource(output_context), ".xlsx")
  named_workbook <- file.path(global_root, workbook_name)
  if (file.exists(named_workbook) || !file.rename(workbook, named_workbook)) {
    stop("Could not name DQA workbook: ", named_workbook, call. = FALSE)
  }
  # Both roots belong exclusively to this run. Keep each audience's relative paths.
  members <- list.files(c(global_root, local_root), recursive = TRUE, full.names = TRUE)
  # On case-insensitive volumes the local report path and staging root coincide.
  members <- members[!grepl("[.]html$", members)]
  archiveManualOutputs(members, module_dirs, "DQA", output_context, member_directory, descriptions = c(
    stats::setNames("enthält die Spaltenbelegung und die Detailblätter.", workbook_name),
    "Value_Summary/" = "enthält Werteverteilungen und Statistiken je Tabelle.",
    "Code_Summary/" = "enthält die Auswertungen der konfigurierten Codes."
  ))

  assets <- file.path(project, "R-Database_Quality_Analysis", "inst", "extdata")
  renderer <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), renderer)
  renderer$loadDqaRenderer(assets, renderer)
  archive <- file.path(module_dirs$global_dir, paste0("DQA_", output_context, ".zip"))
  target <- file.path(module_dirs$local_dir, "reports", "database_quality_analysis")
  measureManualPhase("render", renderer$renderDqa(archive, target))
}
