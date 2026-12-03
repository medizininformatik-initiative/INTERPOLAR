test_that("cohort archive publishes both completed sources with CSV checksums", {
  root <- tempfile("cohort-archive-")
  on.exit(unlink(root, recursive = TRUE))
  module_dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  cohort_dir <- file.path(module_dirs$global_dir, "reports", "cohort_description")
  sources <- c("regular", "broad_consent")
  for (source in sources) {
    directory <- file.path(cohort_dir, source)
    diagnostics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", source)
    dir.create(directory, recursive = TRUE)
    dir.create(diagnostics, recursive = TRUE)
    writeLines(c("Characteristic,N", "Cases,<5"), file.path(directory, "example.csv"))
    writeLines(c("check,count", "example,0"), file.path(directory, "cohort_quality.csv"))
    data.table::fwrite(data.table::data.table(
      file = "example.csv", source = source, ward = "A", phase = "BS", fas = "FAS 1",
      title = "</script>", period = "period", ward_description = "ward"
    ), file.path(directory, "cohort_manifest.csv"))
    writeLines(c("status", "completed"), file.path(diagnostics, "cohort_run_metrics.csv"))
  }
  metrics <- file.path(module_dirs$local_dir, "diagnostics", "cohort_description", "regular", "cohort_run_metrics.csv")
  writeLines(c("status", "running"), metrics)
  expect_error(archiveCohortManualOutput(module_dirs, sources, "context"), "incomplete")
  writeLines(c("status", "completed"), metrics)
  html <- archiveCohortManualOutput(module_dirs, sources, "context")
  archive <- file.path(module_dirs$global_dir, "reports", "Cohort_Description_both_context.zip")
  members <- as.vector(outer(sources, c("example.csv", "cohort_manifest.csv", "cohort_quality.csv"), file.path))
  expect_setequal(utils::unzip(archive, list = TRUE)$Name, c(members, "SHA256SUMS"))
  expect_true(all(file.exists(file.path(cohort_dir, members))))
  sums <- readLines(file.path(cohort_dir, "SHA256SUMS"))
  expect_setequal(substring(sums, 67L), members)
  expect_identical(substr(sums[1L], 1L, 64L), digest::digest(
    file = file.path(cohort_dir, substring(sums[1L], 67L)),
    algo = "sha256"
  ))
  data <- readLines(html, encoding = "UTF-8")
  data <- jsonlite::fromJSON(data[startsWith(data, '{"run":')], simplifyVector = FALSE)
  expect_length(data$views, 2L)
  expect_identical(data$views[[1L]]$selection$title, "</script>")
  rows <- memDecompress(base64enc::base64decode(data$views[[1L]]$rows), type = "gzip", asChar = TRUE)
  expect_identical(jsonlite::fromJSON(rows)[1L, 2L], "<5")

  extracted <- file.path(root, "extracted")
  utils::unzip(archive, exdir = extracted)
  script <- system.file("extdata", "render-cohort-html.R", package = "dataprocessor", mustWork = TRUE)
  script_copy <- file.path(extracted, basename(script))
  expect_true(file.copy(script, script_copy))
  withr::with_dir(extracted, {
    expect_identical(system2(file.path(R.home("bin"), "Rscript"), basename(script_copy)), 0L)
  })
  standalone_html <- readLines(file.path(extracted, "Kohortenbeschreibung.html"), encoding = "UTF-8")
  standalone <- jsonlite::fromJSON(standalone_html[startsWith(standalone_html, '{"run":')], simplifyVector = FALSE)
  expect_identical(standalone$views, data$views)

  writeLines(c("Characteristic,N", "Cases,999"), file.path(extracted, "regular", "example.csv"))
  unlink(file.path(extracted, "broad_consent", "example.csv"))
  withr::with_dir(extracted, {
    expect_identical(system2(file.path(R.home("bin"), "Rscript"), basename(script_copy)), 0L)
  })
  standalone_html <- readLines(file.path(extracted, "Kohortenbeschreibung.html"), encoding = "UTF-8")
  standalone <- jsonlite::fromJSON(standalone_html[startsWith(standalone_html, '{"run":')], simplifyVector = FALSE)
  expect_identical(standalone$checks[["regular/example.csv"]], "Prüfsumme weicht ab")
  expect_identical(standalone$checks[["broad_consent/example.csv"]], "Datei fehlt")
  changed <- memDecompress(base64enc::base64decode(standalone$views[[1L]]$rows), type = "gzip", asChar = TRUE)
  expect_identical(jsonlite::fromJSON(changed)[1L, 2L], "999")
})
