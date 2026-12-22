test_that("case metrics retain missingness, temporal boundaries and distinct codes", {
  cases <- cohortFixture()$cases
  p <- cases[patient_id == "p"]
  expect_equal(p$m67, 1)
  expect_equal(p$m85, 1)
  expect_equal(p$m87, 1)
  expect_true(p$m324)
  expect_false(p$m322)
  expect_true(p$m274)
  expect_true(p$m276)
  expect_false(p$m278)
  expect_true(p$m287)
  expect_equal(p$m339, 2L)
  expect_equal(p$m341, 1L)
  expect_equal(p$m345, 1L)
  expect_true(p$has_qualifying_manual_mrp)
  expect_equal(cases[patient_id == "q"]$m76, 0)
  missing <- cases[patient_id == "missing"]
  expect_false(missing$m65)
  expect_true(is.na(missing$m76))
  expect_false(missing$m291)
  expect_equal(missing$m339, 0)
})

test_that("export and viewer use the last workbook by filename, including renamed templates", {
  assets <- tempfile("cohort-assets-")
  dir.create(assets, recursive = TRUE)
  on.exit(unlink(assets, recursive = TRUE))
  source_dir <- cohortAssetDirectory()
  renderer <- new.env(parent = baseenv())
  sys.source(file.path(source_dir, "render-cohort-html.R"), renderer)
  expect_true(file.copy(file.path(source_dir, "select-cohort-template.R"), assets))
  render <- function() renderer$writeCohortHTML(list(), "test", file.path(assets, "result.html"), asset_dir = assets)
  workbook <- file.path(source_dir, "Tabelle_INTERPOLARweite_Kohortenbeschreibung_2.4.0_v21.xlsx")
  active <- file.path(assets, basename(workbook))
  older <- file.path(assets, "Tabelle_INTERPOLARweite_Kohortenbeschreibung_2.2.0_v18.xlsx")
  writeLines("", older)
  expect_true(file.copy(workbook, active))
  writeLines("", file.path(assets, "~$lock.xlsx"))
  expect_identical(readCohortTemplate(assets), readCohortTemplate())
  expect_no_error(render())

  # Both readers keep the parent's choice even if a later file appears mid-run.
  expected <- readCohortTemplate(assets)
  later <- file.path(assets, "z-later.xlsx")
  writeLines("invalid workbook", later)
  withr::with_envvar(c(INTERPOLAR_COHORT_WORKBOOK = normalizePath(active)), {
    expect_identical(readCohortTemplate(assets), expected)
    expect_no_error(render())
  })
  unlink(later)

  # Renaming the released workbook keeps its contents usable.
  expect_true(file.rename(active, file.path(assets, "z-next.xlsx")))
  expect_identical(readCohortTemplate(assets), readCohortTemplate())
  expect_no_error(render())
  # An older workbook can still define export columns but lack the viewer rules.
  unlink(file.path(assets, "z-next.xlsx"))
  legacy <- openxlsx::loadWorkbook(workbook)
  openxlsx::writeData(legacy, "IP-weite Population (lokal)", "Cases with usable gender.", startCol = "R", startRow = 31)
  openxlsx::saveWorkbook(legacy, older, overwrite = TRUE)
  expect_identical(readCohortTemplate(assets), expected)
  expect_error(render(), "Missing counting rule")
  unlink(older)
  expect_error(readCohortTemplate(assets), "No Excel cohort template")
  expect_error(render(), "No Excel cohort template")
})

test_that("invalid Excel assignments and markers identify the original worksheet position", {
  directory <- tempfile("cohort-template-validation-")
  dir.create(directory)
  on.exit(unlink(directory, recursive = TRUE))
  path <- file.path(directory, "template.xlsx")
  workbook <- openxlsx::createWorkbook()
  openxlsx::addWorksheet(workbook, "IP-weit (lokal expandiert)")
  openxlsx::writeData(workbook, 1, "Characteristic")
  openxlsx::writeData(workbook, 1, rbind(c("Metric ID", "Gender group", "Age group")),
    startCol = 24, startRow = 4, colNames = FALSE
  )
  openxlsx::writeData(workbook, 1, rbind(c("Overall", "x", "x")), startRow = 8, colNames = FALSE)
  headers <- readCohortTemplate()$headers[-1L]
  openxlsx::writeData(workbook, 1, rbind(headers), startCol = 2, startRow = 4, colNames = FALSE)
  assignment <- rbind(c(373, 0, 3))
  openxlsx::writeData(workbook, 1, assignment, startCol = 24, startRow = 8, colNames = FALSE)
  openxlsx::saveWorkbook(workbook, path, overwrite = TRUE)
  expect_identical(readCohortTemplate(directory)$specification$excel_row, 8L)

  invalid <- data.frame(
    column = c(24L, 24L, 25L, 25L, 26L, 26L),
    value = c(373.5, 0, 4, 0.5, -1, 3.5),
    field = rep(c("Metric ID", "Gender group", "Age group"), each = 2L)
  )
  for (i in seq_len(nrow(invalid))) {
    openxlsx::writeData(workbook, 1, assignment, startCol = 24, startRow = 8, colNames = FALSE)
    openxlsx::writeData(workbook, 1, invalid$value[i], startCol = invalid$column[i], startRow = 8)
    openxlsx::saveWorkbook(workbook, path, overwrite = TRUE)
    expect_error(readCohortTemplate(directory), paste0("Invalid ", invalid$field[i], " at Excel row 8"))
  }

  openxlsx::writeData(workbook, 1, assignment, startCol = 24, startRow = 8, colNames = FALSE)
  openxlsx::writeData(workbook, 1, 1, startCol = 25, startRow = 9)
  openxlsx::saveWorkbook(workbook, path, overwrite = TRUE)
  expect_error(readCohortTemplate(directory), "assignment without a result marker at Excel row 9")

  openxlsx::writeData(workbook, 1, "X", startCol = 2, startRow = 8)
  openxlsx::saveWorkbook(workbook, path, overwrite = TRUE)
  expect_error(readCohortTemplate(directory), "Invalid result marker in Excel cell B8")
})

test_that("every expanded result cell is mapped and all populations are exported", {
  fixture <- cohortFixture()
  specification <- readCohortTemplate()$specification
  cells <- calculateCohortCells(fixture$cases, specification)
  expect_false(anyDuplicated(cells$address) > 0)
  expect_equal(cells[address == "C6"]$value, 3)
  expect_false("D6" %in% cells$address)
  expect_true(all(is.na(cells[address %in% c("M9", "N9")]$value)))
  expect_equal(cells[address == "C7"]$value, 3)
  expect_equal(cells[address == "C28"]$value, 1)
  expect_equal(cells[address == "B28"]$value, 1)
  expect_equal(cells[address %in% c("B83", "C83", "D83", "E83")]$value, c(0, 3, 1, 1 / 3))
  expect_equal(cells[address %in% c("B2558", "C2558", "D2558")]$value, c(2, 1, 1))
  expect_equal(cells[address %in% c("E2558", "F2558", "G2558")]$value, numeric())
  directory <- tempfile("cohort-export-")
  on.exit(unlink(directory, recursive = TRUE))
  manifest <- exportCohortDescription(fixture$cases, fixture$wards, "UTC", "test", directory)
  expect_equal(nrow(manifest), 21L)
  expect_true(all(file.exists(file.path(directory, manifest$file))))
  expect_equal(manifest[phase == "BS"]$cases, c(3L, 3L, 1L, 1L, 0L, 0L, 0L))
  expect_true(all(manifest[phase != "BS"]$cases == 0))
  report <- data.table::fread(file.path(directory, manifest$file[1]), colClasses = "character")
  expect_equal(report[2L, Characteristic], "Number of cases")
  expect_equal(report[5L, get("Missing Information")], "0")
  expect_equal(report[2L, N], "<5")
  expect_equal(report[2L, n], "")
  expect_equal(report[82L - 4L, Characteristic], "Cases deceased during hospital stay")
  expect_equal(unlist(report[83L - 4L, .(`Missing Information`, N, n)], use.names = FALSE), c("0", "<5", "<5"))
  expect_false(any(unlist(report) %in% c(fixture$cases$patient_id, fixture$cases$case_id)))
  published <- data.table::fread(file.path(directory, "cohort_manifest.csv"))
  expect_equal(published[phase == "BS"]$cases, c(rep("<5", 4L), rep("0", 3L)))
  expect_equal(published[phase == "BS"]$patients, published[phase == "BS"]$cases)
  expect_equal(maskCohortCounts(c(0:6, NA_integer_)), c("0", rep("<5", 4L), "5", "6", NA_character_))
  expect_true(is.na(report[5L, Median]))
})

test_that("an IP stay must cross midnight in the configured time zone", {
  fixture <- cohortFixture()
  cases <- fixture$cases
  cases[, ip_end := ip_start + 3600]
  expect_equal(nrow(assignCohortPopulations(cases, buildCohortPeriods(fixture$wards), "UTC")), 0L)
  cases[, ip_start := hospital_start + 23 * 3600]
  cases[, ip_end := ip_start + 3600]
  expect_equal(nrow(assignCohortPopulations(cases, buildCohortPeriods(fixture$wards), "UTC")), 3L)
})

test_that("early discharge without a completed MedA excludes only cutoff-dependent counts", {
  # First case has a completed MedA after 24 hours. The other two rely on the 72-hour cutoff.
  cases <- cohortFixture(stay_hours = c(48, 48, 72))$cases
  expect_equal(as.numeric(difftime(cases$code_cutoff, cases$ip_start, units = "hours")), c(24, NA, 72))
  metrics <- c(85L, 87L, 186L, 188L, 190L, 193L, 195L, 234L, 236L, 238L, 241L, 243L)
  for (field in paste0("m", metrics)) {
    expect_equal(cases[[field]], c(1, NA, 0), label = field)
  }
  expect_equal(cases$m198, c(1, 1, 0))
  expect_equal(cases$m246, c(1, 1, 0))
  spec <- readCohortTemplate()$specification[metric_row %in% metrics & gender_group == 0L & age_group == 0L]
  expect_equal(nrow(spec), length(metrics))
  cells <- calculateCohortCells(cases, spec)
  expect_equal(cells[startsWith(address, "B"), value], rep(1, length(metrics)))
  expect_equal(cells[startsWith(address, "C"), value], rep(2, length(metrics)))
})

test_that("general LOINC includes unmapped codes and counts zero for absent criteria", {
  cases <- cohortFixture()$cases
  empty <- data.table::data.table(patient_id = character(), start_datetime = as.POSIXct(character()), code = character())
  ops <- data.table::copy(empty)
  ops[, `:=`(proc_code_code = character(), ops_terminal = logical())]
  obs <- data.table::data.table(
    patient_id = "p", start_datetime = cases$hospital_start[1],
    code = "12345-6", relevant = FALSE, unit_ok = TRUE, numeric_ok = TRUE,
    abnormal = FALSE, normal = TRUE, egfr = FALSE, value_reference = 1
  )
  diagnoses <- data.table::copy(empty)[, con_verificationstatus_code := character()]
  result <- calculateCohortCodeFeatures(cases, diagnoses, empty, obs, ops)
  expect_identical(result$m162, c(TRUE, FALSE, FALSE))
  expect_identical(result$m210, rep(FALSE, 3))
  for (base in c(186L, 198L)) {
    for (field in paste0("m", base + c(0L, 2L, 4L, 9L))) expect_equal(result[[field]], c(1, 0, 0), label = field)
  }
  numeric_codes <- c(67L, 71L, 85L, 87L, 193L, 205L, outer(c(234L, 246L), c(0L, 2L, 4L, 7L, 9L), "+"))
  for (field in paste0("m", numeric_codes)) expect_equal(result[[field]], rep(0, 3), label = field)

  cases[2, code_cutoff := as.POSIXct(NA)]
  cases[3, hospital_end := hospital_start - 1]
  obs[, relevant := TRUE]
  meds <- obs[, .(patient_id, start_datetime, code = "A10BA02")]
  result <- calculateCohortCodeFeatures(cases, diagnoses, meds, obs, ops)
  for (metric in c("m80", "m91", "m162", "m210")) {
    expect_identical(result[[metric]], c(TRUE, NA, FALSE))
  }
  expect_identical(result$m96, c(FALSE, NA, FALSE))
  expect_identical(result$m174, c(TRUE, FALSE, NA))
  expect_equal(result$m198, c(1, 0, 0))
  expect_true(is.na(result$m82[2]))

  # Hospital and MedA cutoff windows can be evaluable for different cases.
  diagnoses <- meds[, .(patient_id, start_datetime, code = "E11.9", icd_terminal = TRUE)]
  ops <- meds[, .(patient_id, start_datetime, proc_code_code = "8-853", ops_terminal = TRUE)]
  result <- calculateCohortCodeFeatures(cases, rbind(diagnoses, diagnoses), meds, obs, ops)
  expect_identical(result$m69, c(TRUE, FALSE, NA))
  expect_equal(result$m71, c(1, 0, 0))
  expect_identical(result$m291, c(TRUE, NA, FALSE))
  expect_identical(result$m312, c(TRUE, NA, FALSE))
  expect_identical(result$m297, c(FALSE, NA, FALSE))
})

test_that("date SD is based on elapsed time across daylight-saving changes", {
  fixture <- cohortFixture()
  cases <- fixture$cases[rep(1:2, 3)]
  times <- as.POSIXct(c("2025-03-29 12:00:00", "2025-03-30 12:00:00"), tz = "Europe/Berlin")
  cases[, hospital_start := rep(times, 3)]
  specification <- readCohortTemplate()$specification[metric_row == 9]
  result <- calculateCohortCells(cases, specification)
  expect_equal(result[address == "L9"]$value, stats::sd(rep(c(0, 23 / 24), 3)), tolerance = 1e-10)
})

test_that("bounded feature batches preserve metric values and case order", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  patients <- paste0("p", seq_len(260L))
  cases <- data.table::data.table(
    patient_id = c(patients, patients[1]), age = 60,
    hospital_start = time, hospital_end = time + 86400, code_cutoff = time + 3600
  )
  events <- data.table::data.table(patient_id = patients[seq(1L, 260L, 2L)], start_datetime = time)
  diagnoses <- data.table::copy(events)[, `:=`(code = "E11.90", con_verificationstatus_code = "confirmed", icd_terminal = TRUE)]
  medications <- data.table::copy(events)[, code := "A10BA02"]
  observations <- data.table::copy(events)[, `:=`(
    code = "62238-1", relevant = TRUE, unit_ok = TRUE, numeric_ok = TRUE,
    abnormal = TRUE, normal = FALSE, egfr = TRUE, value_reference = 80, compatible_unit = TRUE, obs_status = "preliminary"
  )]
  procedures <- data.table::copy(events)[, `:=`(proc_code_code = "8-853", ops_terminal = TRUE)]
  expect_equal(
    calculateCohortCodeFeatures(cases, diagnoses, medications, observations, procedures),
    calculateCohortCodeFeatureBatch(cases, diagnoses, medications, observations, procedures)
  )
})

test_that("Charlson and laboratory statistics use eligible resources from the shared loaders", {
  cases <- cohortFixture()$cases[1]
  time <- cases$hospital_start
  diagnoses <- data.table::data.table(
    patient_id = "p", start_datetime = time, code = "E11.90", icd_terminal = TRUE,
    con_verificationstatus_code = "provisional"
  )
  obs <- data.table::data.table(
    patient_id = "p", start_datetime = time, code = "62238-1", relevant = TRUE,
    unit_ok = TRUE, numeric_ok = TRUE, abnormal = TRUE, normal = FALSE, egfr = TRUE,
    value_reference = 80, compatible_unit = TRUE, obs_status = "preliminary"
  )
  medications <- diagnoses[0, .(patient_id, start_datetime, code)]
  procedures <- diagnoses[0, .(patient_id, start_datetime, proc_code_code = code, ops_terminal = logical())]
  result <- calculateCohortCodeFeatures(cases, diagnoses, medications, obs, procedures)
  expect_true(result$m65)
  expect_false(is.na(result$m76))
  expect_true(result$m162)
  expect_true(result$m166)
  expect_true(result$m274)
  diagnoses[, con_verificationstatus_code := NULL]
  obs[, obs_status := NA_character_]
  result <- calculateCohortCodeFeatures(cases, diagnoses, medications, obs, procedures)
  expect_false(is.na(result$m76))
  expect_true(result$m166)
  expect_true(result$m274)
})

test_that("female gender counts missing, evaluable and female cases separately", {
  cases <- data.table::data.table(
    patient_id = c("p", "p", "q", "r", "s", "t"), age = 50,
    gender = c("female", "female", "male", "other", "other", NA_character_)
  )
  # Both 'other' and 'unknown' enter the calculation as 'other' after case preparation.
  spec <- readCohortTemplate()$specification[metric_row == 31L]
  cells <- calculateCohortCells(cases, spec)
  expect_equal(cells[address %in% c("B31", "C31", "D31"), value], c(1, 5, 2))
  cases[, gender := NA_character_]
  cells <- calculateCohortCells(cases, spec)
  expect_equal(cells[address %in% c("B31", "C31", "D31"), value], c(6, 0, 0))
})

test_that("export and viewer identify moved worksheet fields and report ambiguous headers", {
  directory <- withr::local_tempdir()
  path <- file.path(directory, "fixture.xlsx")
  source(file.path(cohortAssetDirectory(), "select-cohort-template.R"), local = TRUE)
  wb <- openxlsx::createWorkbook()
  expanded <- "IP-weit (lokal expandiert)"
  compact <- "IP-weite Population (lokal)"
  for (sheet in c(expanded, compact)) {
    openxlsx::addWorksheet(wb, sheet)
    openxlsx::writeData(wb, sheet, "Characteristic", startCol = 3)
    openxlsx::writeData(wb, sheet, "Example", startRow = 5, startCol = 3)
  }
  writeRow <- function(sheet, row, values, column = 1L) {
    openxlsx::writeData(wb, sheet, rbind(values), startRow = row, startCol = column, colNames = FALSE)
  }
  writeRow(expanded, 4, c("Age group", "Metric ID", "", "Gender group", rev(names(cohortResultFields))))
  writeRow(expanded, 5, c(0, 6))
  openxlsx::writeData(wb, expanded, 0, startCol = 4, startRow = 5)
  openxlsx::writeData(wb, expanded, "x", startCol = 16, startRow = 5)
  writeRow(compact, 4, c(
    "n — Cases meeting the criterion, or the MRP total where indicated",
    "Missing Information — Cases without an evaluable value", "", "N — Cases with an evaluable value, unless stated otherwise"
  ))
  openxlsx::writeData(wb, compact, "Cases\n---\nCount once.", startRow = 5, startCol = 4)
  openxlsx::saveWorkbook(wb, path, overwrite = TRUE)
  spec <- readCohortTemplate(directory)$specification
  expect_identical(spec$metric_row, 6L)
  expect_identical(spec$mask, "0100000000000")
  expect_identical(readCohortViewerRules(path)$texts[["5"]]$N, "Cases\n---\nCount once.")
  expect_null(readCohortViewerRules(path)$texts[["5"]][["Proportion (estimate)"]])
  openxlsx::writeData(wb, expanded, 328L, startRow = 5, startCol = 2)
  openxlsx::writeData(wb, compact, "MedA inclusion criterion", startRow = 5, startCol = 1)
  openxlsx::saveWorkbook(wb, path, overwrite = TRUE)
  expect_identical(readCohortViewerRules(path)$texts[["5"]][["Proportion (estimate)"]], "MedA inclusion criterion")


  openxlsx::writeData(wb, expanded, "Gender group", startRow = 4)
  openxlsx::saveWorkbook(wb, path, overwrite = TRUE)
  expect_error(readCohortTemplate(directory), "Duplicate column Gender group")
  expect_error(readCohortViewerRules(path), "Duplicate column Gender group")
  openxlsx::writeData(wb, expanded, "Unknown field", startRow = 4)
  openxlsx::saveWorkbook(wb, path, overwrite = TRUE)
  expect_error(readCohortTemplate(directory), "Missing column Age group")
  expect_error(readCohortViewerRules(path), "Missing column Age group")
})

test_that("each published ATC group and OPS chapter counts only its own matches", {
  cases <- cohortFixture()$cases[1L]
  groups <- strsplit("ABCDGHJLMNPRSV", "", fixed = TRUE)[[1L]]
  chapters <- c("1", "3", "5", "8", "9")
  # Each group has one full-length and one short ATC code, in different cases.
  cases <- cases[rep(1L, 2L * length(groups))]
  cases[, patient_id := paste0("patient-", seq_len(.N))]
  group <- rep(groups, each = 2L)
  full <- rep(c(TRUE, FALSE), length(groups))
  atc <- cases[, .(patient_id, start_datetime = hospital_start, code = ifelse(full, paste0(group, "01AA01"), group))]
  chapter <- rep(chapters, length.out = nrow(cases))
  ops <- cases[, .(patient_id, start_datetime = hospital_start, proc_code_code = paste0(chapter, "-123"), ops_terminal = full)]
  diagnoses <- atc[0, .(patient_id, start_datetime, code, icd_terminal = logical())]
  observations <- atc[0, .(patient_id, start_datetime, code,
    relevant = logical(), unit_ok = logical(),
    numeric_ok = logical(), normal = logical(), abnormal = logical(), egfr = logical(), value_reference = numeric()
  )]
  features <- calculateCohortCodeFeatures(cases, diagnoses, atc, observations, ops)
  for (i in seq_along(groups)) {
    metric <- 91L + 5L * (i - 1L)
    expect_identical(features[[paste0("m", metric)]], group == groups[i])
    expect_identical(features[[paste0("m", metric + 2L)]], group == groups[i] & full)
  }
  for (i in seq_along(chapters)) {
    metric <- 297L + 5L * (i - 1L)
    expect_identical(features[[paste0("m", metric)]], chapter == chapters[i])
    expect_identical(features[[paste0("m", metric + 2L)]], chapter == chapters[i] & full)
  }
})

test_that("V21 protects small numeric and date groups and preserves midnight in the CSV", {
  template <- readCohortTemplate()
  spec <- template$specification[metric_row %in% c(9L, 21L) & gender_group == 0L & age_group == 0L]
  path <- tempfile(fileext = ".csv")
  on.exit(unlink(path))
  # A missing sixth value must not count towards the publication threshold.
  cases <- data.table::data.table(
    patient_id = 1:6, age = c(NA_integer_, 71:75),
    hospital_start = as.POSIXct(c(NA_character_, rep("2026-03-19 23:00:00", 5)), tz = "UTC")
  )
  for (size in c(1L, 4L, 5L)) {
    cells <- calculateCohortCells(cases[seq_len(size + 1L)], spec)
    writeCohortCsv(template, 9L, cells, path, "Europe/Berlin")
    rows <- data.table::fread(path, colClasses = "character")[c(9L, 21L) - 4L]
    stats <- rows[, .(Median, Q1, Q3, Mean, SD, Minimum, Maximum)]
    if (size < 5L) {
      expect_identical(rows$N, c("<5", "<5"))
      expect_true(all(is.na(stats)))
    } else {
      expect_identical(rows$N, c("5", "5"))
      expect_equal(unlist(stats[1L, -5L], use.names = FALSE), rep("2026-03-20 00:00:00", 6))
      expect_equal(stats$SD[1L], "0")
      expect_equal(as.numeric(unlist(stats[2L])), c(73, 72, 74, 73, stats::sd(71:75), 71, 75))
    }
  }
})

test_that("published proportions and both confidence bounds protect masked case counts", {
  template <- list(labels = c(rep("", 4), paste0("Row ", 5:10)), headers = c("Characteristic", names(cohortResultFields)))
  cells <- data.table::data.table(
    address = paste0(rep(LETTERS[2:7], 6), rep(5:10, each = 6)),
    value = c(
      0, 100, 3, .03, .01, .08,
      0, 4, 0, 0, 0, .49,
      0, 4, 1, .25, .05, .70,
      0, 100, 5, .05, .02, .11,
      0, 5, 0, 0, 0, .43,
      2, 100, 10, .1, .05, .17
    )
  )
  path <- tempfile(fileext = ".csv")
  on.exit(unlink(path))
  writeCohortCsv(template, integer(), cells, path, "UTC")
  published <- data.table::fread(path, colClasses = "character", na.strings = NULL)
  expect_identical(published$N, c("100", "<5", "<5", "100", "5", "100"))
  expect_identical(published$n, c("<5", "0", "<5", "5", "0", "10"))
  expect_identical(published[["Missing Information"]][6], "<5")
  expect_identical(published[["Proportion (estimate)"]], c(rep("NA", 3), "0.05", "0", "0.1"))
  expect_identical(published[["Proportion (lower bound 95% CI)"]], c(rep("NA", 3), "0.02", "0", "0.05"))
  expect_identical(published[["Proportion (upper bound 95% CI)"]], c(rep("NA", 3), "0.11", "0.43", "0.17"))
  expect_equal(cells[address == "E5", value], .03)
})
