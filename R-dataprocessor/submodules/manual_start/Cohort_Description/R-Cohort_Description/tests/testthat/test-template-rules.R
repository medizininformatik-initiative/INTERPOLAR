test_that("gender counting rules remain distinct and fully wrapped in the template", {
  assets <- system.file("extdata", package = "CohortDescription")
  reader <- new.env(parent = globalenv())
  sys.source(file.path(assets, "select-cohort-template.R"), reader)
  path <- reader$selectCohortTemplate(file.path(assets, "viewer"))
  gender <- reader$readCohortViewerRules(path)$texts[["31"]]
  expect_match(gender[["Missing Information"]], "within the selected cohort", ignore.case = TRUE)
  expect_false(grepl("Count cases with pat_gender = female", gender$N, fixed = TRUE))
  expect_match(gender$n, "Count cases with pat_gender = female", fixed = TRUE)

  workbook <- openxlsx::loadWorkbook(path)
  # The manually verified row height must not regress to a single-line default.
  expect_gte(as.numeric(workbook$rowHeights[[1L]]["31"]), 75)
  for (column in 17:19) {
    styles <- Filter(function(style) {
      style$sheet == "IP-weite Population (lokal)" && any(style$rows == 31L & style$cols == column)
    }, workbook$styleObjects)
    expect_true(length(styles) > 0L)
    expect_true(all(vapply(styles, function(style) isTRUE(style$style$wrapText), logical(1))))
  }
})
