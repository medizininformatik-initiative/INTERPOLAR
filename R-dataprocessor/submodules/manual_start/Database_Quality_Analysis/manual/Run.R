publish <- function(module_dirs, sources, output_context) {
  member_directory <- file.path("reports", basename(project))
  global_root <- file.path(module_dirs$global_dir, member_directory)
  local_root <- file.path(module_dirs$local_dir, member_directory)
  workbook <- list.files(global_root, pattern = "[.]xlsx$", full.names = TRUE)
  if (length(workbook) != 1L || !dir.exists(file.path(global_root, "Value_Summary"))) {
    stop("Incomplete DQA output.", call. = FALSE)
  }
  named_workbook <- paste0(tools::file_path_sans_ext(workbook), "_", output_context, ".xlsx")
  if (file.exists(named_workbook) || !file.rename(workbook, named_workbook)) {
    stop("Could not name DQA workbook: ", named_workbook, call. = FALSE)
  }
  # Both roots belong exclusively to this run. Keep each audience's relative paths.
  members <- list.files(c(global_root, local_root), recursive = TRUE, full.names = TRUE)
  archiveManualOutputs(members, module_dirs, basename(project), output_context, member_directory)
}
