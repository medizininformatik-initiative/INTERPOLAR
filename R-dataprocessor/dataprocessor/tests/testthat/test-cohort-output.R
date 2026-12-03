test_that("cohort archive keeps both manifest paths and requires completion", {
  root <- tempfile("cohort-archive-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  cohort_dir <- file.path(module_dirs$global_dir, "reports", "cohort_description")
  sources <- c("regular", "broad_consent")
  for (source in sources) {
    directory <- file.path(cohort_dir, source)
    dir.create(directory, recursive = TRUE)
    writeLines(source, file.path(directory, "example.xlsx"))
    writeLines(c("file", "example.xlsx"), file.path(directory, "cohort_manifest.csv"))
    writeLines(c("status", "completed"), file.path(directory, "cohort_run_metrics.csv"))
  }
  writeLines("Report notes", file.path(cohort_dir, "README.md"))
  metrics <- file.path(cohort_dir, "regular", "cohort_run_metrics.csv")
  writeLines(c("status", "running"), metrics)
  expect_error(archiveCohortManualOutput(module_dirs, sources, "context"), "incomplete")
  expect_true(file.exists(file.path(cohort_dir, "broad_consent", "example.xlsx")))
  writeLines(c("status", "completed"), metrics)
  archiveCohortManualOutput(module_dirs, sources, "context")
  archive <- file.path(module_dirs$global_dir, "reports", "Cohort_Description_both_context.zip")
  expect_setequal(
    utils::unzip(archive, list = TRUE)$Name,
    c("README.md", as.vector(outer(sources, c("example.xlsx", "cohort_manifest.csv", "cohort_run_metrics.csv"), file.path)))
  )
  expect_false(file.exists(file.path(cohort_dir, "regular", "example.xlsx")))
})
