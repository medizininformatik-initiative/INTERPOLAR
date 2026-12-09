test_that("the release batch includes MRP Check after the existing analyses", {
  manual_dir <- normalizePath(testthat::test_path("..", "..", "..", ".."))
  analyses <- dataprocessor:::readBatchAnalyses(
    file.path(manual_dir, "batch.toml"),
    list.dirs(manual_dir, recursive = FALSE)
  )
  expect_identical(analyses, c(
    "cohort-description", "statistical-reports", "database-quality-analysis", "mrp-check"
  ))
})
