cohortPoolEnvironment <- function() {
  assets <- testthat::test_path("../../../submodules/manual_start/Cohort_Description/R-Cohort_Description/inst/extdata")
  env <- new.env(parent = baseenv())
  for (file in c("cohort-pooling.R", "cohort-excel.R", "aggregate-cohort.R", "select-cohort-template.R", "../../../../report-inputs.R")) {
    sys.source(file.path(assets, file), env)
  }
  env$assets <- assets
  env
}

test_that("cohort pooling preserves distinct denominators and within/between variation", {
  env <- cohortPoolEnvironment()
  raw <- list(c(5, 9), c(21, 24, 28, 30), 17)
  sizes <- lengths(raw)
  moments <- env$poolCohortMoments(sizes, vapply(raw, mean, numeric(1)), vapply(raw, stats::sd, numeric(1)))
  expect_equal(moments$mean, mean(unlist(raw)))
  expect_equal(moments$sd, stats::sd(unlist(raw)))
  expect_true(is.na(env$poolCohortMoments(1, 7, NA_real_)$sd))
  expect_true(is.na(env$poolCohortMoments(0, NA_real_, NA_real_)$mean))
  x <- data.table::data.table(site = c("A", "B"), N = c("10", "30"), n = c("5", "9"), Mean = "10", SD = "3", Characteristic = "Example")
  x[["Missing Information"]] <- c("0", "5")
  x[["Proportion (estimate)"]] <- c("0.5", "0.3")
  result <- env$combineCohortRow(x, 3)
  expect_equal(result$proportion, 14 / 40)
  expect_equal(result$missing, 5)
  expect_equal(result$K, 2)
  expect_equal(result$K_expected, 3)
  expect_true(is.na(env$combineCohortRow(x, 2, "Number of patients")$N))
  x$n[1] <- "<5"
  expect_true(is.na(env$combineCohortRow(x, 2)$proportion))
  expect_error(env$combineCohortRow(rbind(x, x), 2))
})

test_that("median meta-analysis uses REML and modified Knapp-Hartung limits", {
  env <- cohortPoolEnvironment()
  one <- env$medianMetaAnalysis(3, 2)
  expect_equal(one$location, 3)
  expect_true(is.na(one$lower))
  pair <- env$medianMetaAnalysis(c(30, 50), c(4, 4))
  expect_equal(pair$tau2, 196, tolerance = 1e-6)
  expect_equal(pair$location, 40)
  expect_equal(pair$upper, 40 + stats::qt(.975, 1) * 10, tolerance = 1e-6)
  same <- env$medianMetaAnalysis(c(10, 10, 10), c(2, 3, 6))
  expect_equal(same$tau2, 0)
  expect_equal(same$lower, 10 - stats::qt(.975, 2))
  expect_error(env$medianMetaAnalysis(c(5, 10), c(1, 0)))
  input <- data.table::data.table(
    site = c("A", "B", "C"), N = "10", Median = c("30", "50", "80"),
    bootstrap_variance = c("4", "4", "0"), bootstrap_valid = "100", method_status = "approved"
  )
  result <- env$cohortMedianContributions(input)
  expect_equal(result$K, rep(2, 3))
  expect_true(is.na(result$weight[3]))
  expect_match(result$reason[3], "Schätzvarianz")
  expect_equal(result$status, rep("explorativ", 3))
})

test_that("Template mapping checks label shifts and excludes unsupported rows", {
  env <- cohortPoolEnvironment()
  rows <- data.table::data.table(
    source = "regular", phase = "BS", fas = "FAS 1", compact_row = c(6, 21, 64, 67, 361),
    subgroup = "", excel_row = c(6, 21, 85, 105, 2500), missing = 0, N = 12, n = NA_real_, proportion = NA_real_
  )
  for (template in env$cohortTemplates) {
    updates <- env$cohortTemplateUpdates(file.path(env$assets, template), rows, data.frame())
    expect_setequal(updates$cell, c("E1", "F6", "E24", "F24", "E69", "F69"))
  }
})

test_that("central import keeps wards separate and records unusable deliveries", {
  env <- cohortPoolEnvironment()
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  workbook <- env$selectCohortTemplate(env$assets)
  rules <- c(list(template = basename(workbook)), env$readCohortViewerRules(workbook))
  expanded <- env$readCohortSheet(workbook, "IP-weit (lokal expandiert)", c("Characteristic", "Metric ID"))
  folder <- file.path(root, "staging")
  dir.create(file.path(folder, "regular"), recursive = TRUE)
  jsonlite::write_json(rules, file.path(folder, "count_rules.json"), auto_unbox = TRUE)
  table <- expanded[-(1:4), 1:14]
  table[is.na(table)] <- ""
  for (field in names(table)[-1]) table[[field]] <- ifelse(table[[field]] == "x", "NA", "")
  table$N[2] <- "15"
  table$N[3] <- "14"
  for (file in c("ward.csv", "site.csv")) data.table::fwrite(table, file.path(folder, "regular", file))
  manifest <- data.frame(
    file = c("ward.csv", "site.csv"), source = "regular", ward = c("Station", "Gesamt"),
    phase = "BS", fas = "FAS 1", period = "2026", definition_status = "agreed", level = c("ward", "site"),
    release_status = "approved", cutoff = "2026-03-01", data_version = "1", config_version = "1", analysis_version = "1"
  )
  extra <- manifest[rep(2L, 3L), ]
  extra$fas <- c("FAS 4", "FAS 4.1", "FAS 4.2")
  extra$file <- paste0(extra$fas, ".csv")
  for (file in extra$file) data.table::fwrite(table, file.path(folder, "regular", file))
  manifest <- rbind(manifest, extra)
  for (site in c("A", "B", "C")) {
    dir.create(file.path(root, site))
    archive <- file.path(root, site, "Cohort_Description_2026-12-10_10-16-00.zip")
    if (site == "C") {
      writeLines("damaged", archive)
      next
    }
    if (site == "B") manifest$release_status <- "pending"
    data.table::fwrite(manifest, file.path(folder, "regular", "cohort_manifest.csv"))
    files <- c(list.files(file.path(folder, "regular")), "count_rules.json")
    files <- ifelse(files == "count_rules.json", files, file.path("regular", files))
    sums <- vapply(file.path(folder, files), function(path) digest::digest(file = path, algo = "sha256"), character(1))
    writeLines(paste(sums, files, sep = "  "), file.path(folder, "SHA256SUMS"))
    zip::zip(archive, files = c(files, "SHA256SUMS"), root = folder, mode = "mirror")
  }
  runs <- env$reportInputs(root, NULL, "^Cohort_Description_.*[.]zip$")
  tables <- env$cohortWorkbookData(runs, env$assets)
  expect_setequal(tables$Gesamtkohorte[excel_row == 6, fas], c("FAS 1", "FAS 4", "FAS 4.1", "FAS 4.2"))
  tables$Gesamtkohorte <- tables$Gesamtkohorte[fas == "FAS 1"]
  expect_equal(tables$Gesamtkohorte[excel_row == 6, N], 15)
  expect_identical(tables$Gesamtkohorte[excel_row == 6, definition], "Report the count in N. Count each hospital case once.")
  expect_true(is.na(tables$Gesamtkohorte[excel_row == 7, N]))
  expect_equal(tables$Gesamtkohorte[excel_row == 6, K], 1)
  expect_equal(tables$Gesamtkohorte[excel_row == 6, K_expected], 3)
  expect_setequal(tables$Lieferumfang_Pruefung$site, c("A", "B", "C"))
  expect_true(any(tables$Lieferumfang_Pruefung$status == "Freigabe fehlt"))
})
