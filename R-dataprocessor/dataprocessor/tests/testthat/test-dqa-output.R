test_that("DQA publishes one checked archive per audience with relative member paths", {
  project <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis")
  hooks <- loadManualSubmodule(project)
  root <- tempfile("dqa-export-")
  on.exit(unlink(root, recursive = TRUE))
  for (enabled in c(FALSE, TRUE)) {
    dirs <- list(global_dir = file.path(root, enabled, "global"), local_dir = file.path(root, enabled, "local"))
    writeMember <- function(directory, relative, value) {
      path <- file.path(directory, "reports", basename(project), relative)
      dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
      writeLines(value, path)
    }
    writeMember(dirs$global_dir, "Count.xlsx", "workbook")
    writeMember(dirs$global_dir, "Value_Summary/FHIR/observation.csv", "values")
    code <- "Code_Summary/Codes/Observation_all.csv"
    if (enabled) {
      writeMember(dirs$global_dir, code, "<5")
      writeMember(dirs$local_dir, code, "1")
    }
    hooks$publish(dirs, NULL, "context")
    archive <- paste0(basename(project), "_context.zip")
    local_zip <- file.path(dirs$local_dir, "reports", archive)
    expect_identical(file.exists(local_zip), enabled)
    for (target in if (enabled) c("global", "local") else "global") {
      zip <- if (target == "local") local_zip else file.path(dirs$global_dir, archive)
      members <- c(
        "run_summary.csv", "SHA256SUMS", if (enabled) code,
        if (target == "global") c("Count_context.xlsx", "Value_Summary/FHIR/observation.csv")
      )
      expect_setequal(utils::unzip(zip, list = TRUE)$Name, members)
      out <- tempfile(tmpdir = root)
      utils::unzip(zip, exdir = out)
      sums <- readLines(file.path(out, "SHA256SUMS"))
      expect_setequal(substring(sums, 67L), setdiff(members, "SHA256SUMS"))
      for (line in sums) {
        expect_identical(substr(line, 1L, 64L), digest::digest(file = file.path(out, substring(line, 67L)), algo = "sha256"))
      }
      if (enabled) expect_identical(readLines(file.path(out, code)), if (target == "global") "<5" else "1")
    }
  }
})
