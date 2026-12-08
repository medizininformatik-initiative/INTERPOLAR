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
    context <- "2026-12-08_12-00-00_toolchain-2.2.2_regular"
    hooks$publish(dirs, NULL, context)
    archive <- paste0("DQA_", context, ".zip")
    local_zip <- file.path(dirs$local_dir, "reports", archive)
    expect_identical(file.exists(local_zip), enabled)
    for (target in if (enabled) c("global", "local") else "global") {
      zip <- if (target == "local") local_zip else file.path(dirs$global_dir, archive)
      members <- c(
        "README.txt", "run_summary.csv", "SHA256SUMS", if (enabled) code,
        if (target == "global") c("Count_Summary_regular.xlsx", "Value_Summary/FHIR/observation.csv")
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

test_that("published DQA workbook and value CSV mask counts and preserve measurements", {
  project <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis")
  root <- tempfile("dqa-counts-")
  on.exit(unlink(root, recursive = TRUE))
  dirs <- list(global_dir = file.path(root, "global"), local_dir = file.path(root, "local"))
  writer <- new.env(parent = environment())
  writer$MODULE_DIRS <- dirs
  for (script in list.files(file.path(project, "R-Database_Quality_Analysis", "R"), pattern = "[.]R$", full.names = TRUE)) {
    sys.source(script, writer)
  }

  counts <- c(0:5, NA_integer_)
  expected <- c("0", rep("<5", 4), "5", NA_character_)
  subdir <- file.path("reports", basename(project))
  sheet <- data.table::data.table(TABLE_NAME = "example", COLUMN_NAME = letters[1:7])
  sheet[, `:=`("count per PID" = counts, "IMP" = rev(counts))]
  writer$writeExcelFile(list(FHIR = sheet), "Count", subdir = subdir, count_columns = c("count per PID", "IMP"))
  values <- data.table::data.table(DISTINCT_VALUES = counts, EMPTY = rev(counts), MIN = counts)
  values[, VALUE_COUNTS := vapply(counts, function(count) {
    writer$formatValueCounts(c("1: 2", "rare"), c(5L, count))
  }, character(1))]
  writer$writeGlobalValueSummaryFiles(list(example = values), file.path(dirs$global_dir, subdir, "Value_Summary"))
  loadManualSubmodule(project)$publish(dirs, NULL, "test")
  out <- file.path(root, "extracted")
  utils::unzip(file.path(dirs$global_dir, "DQA_test.zip"), exdir = out)
  workbook <- openxlsx::read.xlsx(list.files(out, pattern = "[.]xlsx$", full.names = TRUE))
  expect_identical(workbook[[3L]], expected)
  expect_identical(workbook$IMP, rev(expected))
  csv <- data.table::fread(file.path(out, "Value_Summary", "FHIR", "example.csv"), na.strings = "")
  expect_identical(csv$DISTINCT_VALUES, expected)
  expect_identical(csv$EMPTY, rev(expected))
  expect_identical(csv$MIN, counts)
  expect_identical(csv$VALUE_COUNTS, c(
    "'1: 2': 5", rep("'1: 2': 5; Other (count < 5): <5", 4),
    "'1: 2': 5; 'rare': 5", "'1: 2': 5"
  ))
})
