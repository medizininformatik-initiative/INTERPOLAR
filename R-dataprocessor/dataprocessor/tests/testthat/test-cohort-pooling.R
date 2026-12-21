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
  expect_identical(result$mean, 10)
  expect_true(is.na(env$combineCohortRow(x, 2, "Number of patients")$N))
  x$n[1] <- "<5"
  expect_true(is.na(env$combineCohortRow(x, 2)$proportion))
  expect_error(env$combineCohortRow(rbind(x, x), 2))
})

test_that("pooled dates use elapsed days, including across Berlin time changes", {
  env <- cohortPoolEnvironment()
  withr::local_timezone("UTC")
  x <- data.table::data.table(
    site = c("A", "B"), N = "20", n = "", SD = "2", Characteristic = "Hospital", metric = 9L,
    Mean = c("2026-03-28 10:00:00", "2026-03-30 10:00:00")
  )
  x[["Missing Information"]] <- "0"
  x[["Proportion (estimate)"]] <- ""
  result <- env$combineCohortRow(x, 2)
  # 47 hours separate these local times. Also check the shared median formatter.
  expect_identical(env$formatCohortTime(result$mean), "2026-03-29 10:30:00")
  expect_equal(result$sd, sqrt((38 * 4 + 40 * (47 / 48)^2) / 39))
  expect_match(env$cohortMedianInterval(result$mean, result$mean, result$mean, TRUE), "^2026-03-29 10:30:00")

  x$N <- c("10", "30")
  x$Mean <- c("2026-10-24 10:00:00", "2026-10-26 10:00:00")
  x$SD[2L] <- "NA"
  result <- env$combineCohortRow(x, 2)
  expect_identical(env$formatCohortTime(result$mean), "2026-10-25 21:45:00")
  expect_true(is.na(result$sd))
  for (stamp in c("2026-03-29 02:30:00", "2026-10-25 02:30:00", "invalid", "NA", NA_character_)) {
    x$Mean[2L] <- stamp
    result <- env$combineCohortRow(x, 2)
    expect_equal(result$N, 40)
    expect_true(is.na(result$mean) && is.na(result$sd))
    expect_match(result$mean_status, "Zeitpunkt")
  }
  x$N[2L] <- "0"
  expect_identical(env$formatCohortTime(env$combineCohortRow(x, 2)$mean), x$Mean[1L])
  x$N[2L] <- "<5"
  expect_true(is.na(env$combineCohortRow(x, 2)$mean))
})

medianFixture <- function() {
  data.table::data.table(
    site = c("A", "A", "B", "C"), ward = c("1", "2", "1", "1"),
    source = "regular", phase = "BS", fas = "FAS 1", input_version = "2.3.0",
    excel_row = 15L, compact_row = 15L, metric = 15L, subgroup = "",
    N = c("100", "120", "105", "90"), Q1 = c("1", "2", "2", "3"),
    Median = as.character(4:7), Q3 = as.character(8:11)
  )
}

medianKeys <- c("source", "phase", "fas", "input_version", "excel_row", "compact_row", "metric", "subgroup")

test_that("station quartiles reproduce the nested example in #1599 and fill J without site totals", {
  testthat::skip_if_not_installed("metamedian")
  testthat::skip_if_not_installed("metafor")
  env <- cohortPoolEnvironment()
  input <- medianFixture()
  result <- env$cohortMedianContributions(input, medianKeys)
  expect_equal(round(result$se, 5), c(0.65036, 0.57684, 0.72535, 0.78347))
  expect_equal(round(result$weight, 2), c(17.62, 21.68, 31.09, 29.61))
  expect_equal(sum(result$weight), 100)
  expect_equal(result$location[1], stats::weighted.mean(as.numeric(input$Median), result$weight))
  expect_equal(round(unlist(result[1, .(location, lower, upper)]), 3), c(location = 5.727, lower = 4.275, upper = 7.178))
  expect_true(all(result$K == 3L & result$wards == 4L))
  expect_equal(result$location, rep(result$location[1], 4))
  for (template in env$cohortTemplates) {
    updates <- env$cohortTemplateUpdates(file.path(env$assets, template), data.table::data.table(), result)
    expect_setequal(updates$cell, c("E1", "J15"))
    expect_match(updates[cell == "J15", value], "5.726")
  }
})

test_that("only distinct sites using the same definitions contribute to a pooled estimate", {
  env <- cohortPoolEnvironment()
  x <- medianFixture()
  x[3, input_version := "2.4.0"]
  x[4, fas := "FAS 2.2"]
  result <- env$cohortMedianContributions(x, medianKeys)
  expect_true(all(is.na(result$location) & is.na(result$weight)))
  expect_true(all(grepl("Weniger als zwei", result$status)))
})

test_that("unusable quartiles and masked N remain visible without model weights", {
  testthat::skip_if_not_installed("metamedian")
  testthat::skip_if_not_installed("metafor")
  env <- cohortPoolEnvironment()
  input <- medianFixture()
  bad <- input[rep(1L, 4L)]
  bad[, `:=`(site = letters[1:4], Q1 = c("0", "7", "", "2"), Q3 = c("0", "8", "7", "8"))]
  bad[1, Median := "0"]
  bad[4, N := "<5"]
  result <- env$cohortMedianContributions(rbind(bad, input[3:4]), medianKeys)
  expect_true(all(nzchar(result$reason[1:4]) & is.na(result$weight[1:4])))
  expect_true(all(result$K == 2L & result$wards == 2L))
  expect_true(all(is.finite(result$location)))
  expect_match(result$status[1], "eine Station je Standort")
  expect_equal(result$N[4], "<5")
  expect_equal(sum(result$weight, na.rm = TRUE), 100)
  input[1, Q1 := Median]
  tied <- env$cohortMedianContributions(input, medianKeys)
  expect_match(tied$reason[1], "Warnung")
  expect_true(all(grepl("QE-Warnung", tied$estimate_ci)))
})

test_that("a failed fit affects only its own row and dates retain local time", {
  testthat::skip_if_not_installed("metamedian")
  testthat::skip_if_not_installed("metafor")
  env <- cohortPoolEnvironment()
  numbers <- medianFixture()
  dates <- medianFixture()
  dates[, `:=`(
    metric = 9L, excel_row = 9L, compact_row = 9L, Q1 = "2026-03-01 10:00:00",
    Median = "2026-03-10 10:00:00", Q3 = "2026-03-16 10:00:00"
  )]
  fit <- env$medianMetaAnalysis
  env$medianMetaAnalysis <- function(site, ward, medians, se) {
    if (medians[1] == 4) stop("synthetic model failure")
    fit(site, ward, medians, se)
  }
  result <- env$cohortMedianContributions(rbind(numbers, dates), medianKeys)
  expect_true(all(is.na(result[metric == 15, weight])))
  expect_match(result$status[1], "synthetic model failure")
  expect_true(all(startsWith(result[metric == 9, estimate_ci], "2026-03-10 10:00:00")))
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

writeCohortPoolArchives <- function(env, root, sites, site_means = NULL) {
  workbook <- env$selectCohortTemplate(env$assets)
  rules <- c(list(template = basename(workbook)), env$readCohortViewerRules(workbook))
  expanded <- env$readCohortSheet(workbook, "IP-weit (lokal expandiert)", c("Characteristic", "Metric ID"))
  folder <- tempfile("staging-")
  on.exit(unlink(folder, recursive = TRUE))
  dir.create(file.path(folder, "regular"), recursive = TRUE)
  data.table::fwrite(data.frame(check = "patients_before_overlap_check", count = 15L), file.path(folder, "regular", "cohort_quality.csv"))
  jsonlite::write_json(rules, file.path(folder, "count_rules.json"), auto_unbox = TRUE)
  table <- expanded[-(1:4), 1:14]
  table[is.na(table)] <- ""
  for (field in names(table)[-1]) table[[field]] <- ifelse(table[[field]] == "x", "NA", "")
  table$N[2] <- "15"
  table$N[3] <- "14"
  table[15 - 4, c("N", "Q1", "Median", "Q3")] <- c("12", "2", "3", "7")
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
  for (site in sites) {
    dir.create(file.path(root, site))
    archive <- file.path(root, site, "Cohort_Description_2026-12-10_10-16-00.zip")
    if (site == "C") {
      writeLines("damaged", archive)
      next
    }
    manifest$title <- site
    manifest$ward_description <- manifest$ward
    manifest$release_status <- if (site == "B") "pending" else "approved"
    if (!is.null(site_means)) {
      table[c(9, 10, 12, 13) - 4, c("N", "Mean", "SD")] <- list("20", site_means[[site]], "2")
      table[15 - 4, c("Mean", "SD")] <- c("4", "1")
      data.table::fwrite(table, file.path(folder, "regular", "site.csv"))
    }
    data.table::fwrite(manifest, file.path(folder, "regular", "cohort_manifest.csv"))
    files <- c(list.files(file.path(folder, "regular")), "count_rules.json")
    files <- ifelse(files == "count_rules.json", files, file.path("regular", files))
    sums <- vapply(file.path(folder, files), function(path) digest::digest(file = path, algo = "sha256"), character(1))
    writeLines(paste(sums, files, sep = "  "), file.path(folder, "SHA256SUMS"))
    zip::zip(archive, files = c(files, "SHA256SUMS"), root = folder, mode = "mirror")
  }
}

test_that("all four time metrics pool alongside numeric means in the combined report", {
  env <- cohortPoolEnvironment()
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  stamps <- c(A = "2026-03-10 10:00:00", D = "2026-03-12 10:00:00")
  writeCohortPoolArchives(env, root, names(stamps), stamps)
  runs <- env$reportInputs(root, NULL, "^Cohort_Description_.*[.]zip$")
  tables <- env$cohortWorkbookData(runs, env$assets)
  totals <- tables$Gesamtkohorte[fas == "FAS 1"]
  dates <- totals[metric %in% c(9, 10, 12, 13)]
  expect_identical(dates$mean_timestamp, rep("2026-03-11 10:00:00", 4L))
  expect_equal(dates$N, rep(40, 4L))
  expect_equal(dates$sd, rep(sqrt(192 / 39), 4L))
  expect_true(all(grepl("Tage", dates$sd_status)))
  expect_identical(totals[metric == 15, mean], 4)
  expect_true(is.na(totals[metric == 15, mean_timestamp]))
  expect_identical(tables$Standortvergleich[level == "site" & metric == 9 & fas == "FAS 1", Mean], unname(stamps))

  # The summary workbook keeps numbers and local timestamps in separate columns.
  path <- file.path(root, "summary.xlsx")
  env$writeCohortWorkbook(tables, path)
  sheet <- openxlsx::read.xlsx(path, sheet = "Gesamtkohorte")
  site_rows <- sheet[sheet$fas == "FAS 1", ]
  expect_identical(site_rows$mean_timestamp[site_rows$metric == 9], "2026-03-11 10:00:00")
  expect_true(is.na(site_rows$mean[site_rows$metric == 9]))
  expect_equal(site_rows$mean[site_rows$metric == 15], 4)
})

test_that("the generator publishes approved totals without the LibreOffice adapter", {
  env <- cohortPoolEnvironment()
  input <- withr::local_tempdir()
  target <- withr::local_tempdir()
  assets <- withr::local_tempdir()
  writeCohortPoolArchives(env, input, c("A", "D"))

  # Run the real CLI with the read-only templates and no UNO or Java files.
  files <- c(
    "render-cohort-html.R", "aggregate-cohort.R", "select-cohort-template.R",
    "cohort-pooling.R", "cohort-summary.js", "../../../../report-inputs.R", env$cohortTemplates
  )
  expect_true(all(file.copy(file.path(env$assets, files), assets)))
  script <- file.path(assets, "render-cohort-html.R")
  run <- function(source) system2(file.path(R.home("bin"), "Rscript"), shQuote(c(script, source, target)))
  expect_identical(run(input), 0L)
  expect_setequal(list.files(target), c("A", "D", "Standortvergleich.html", "outputGlobal_Gesamt.xlsx"))
  totals <- openxlsx::read.xlsx(file.path(target, "outputGlobal_Gesamt.xlsx"), sheet = "Gesamtkohorte")
  expect_equal(totals$N[totals$excel_row == 6 & totals$fas == "FAS 1"], 30)

  archive <- list.files(file.path(input, "A"), full.names = TRUE)
  expect_identical(run(archive), 0L)
  stem <- tools::file_path_sans_ext(basename(archive))
  expect_true(all(file.exists(file.path(target, paste0(stem, c(".html", ".xlsx"))))))
  expect_length(list.files(target, pattern = "Population_.*[.]xlsx$", recursive = TRUE), 0L)
})

test_that("central import keeps wards separate and records unusable deliveries", {
  env <- cohortPoolEnvironment()
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  writeCohortPoolArchives(env, root, c("A", "B", "C"))
  runs <- env$reportInputs(root, NULL, "^Cohort_Description_.*[.]zip$")
  tables <- env$cohortWorkbookData(runs, env$assets)
  expect_identical(tables$SAP_Medianen_MA[excel_row == 15, ward], "Station")
  expect_identical(tables$SAP_Medianen_MA[excel_row == 15, site], "A")
  expect_true(all(is.na(tables$SAP_Medianen_MA$location)))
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

test_that("copies of a ZIP remain visible but contribute neither totals nor ward medians", {
  env <- cohortPoolEnvironment()
  sys.source(file.path(env$assets, "render-cohort-html.R"), env)
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  writeCohortPoolArchives(env, root, c("A", "D"))
  dir.create(file.path(root, "B"))
  copy <- file.path(root, "B", "Cohort_Description_copy.zip")
  expect_true(file.copy(list.files(file.path(root, "A"), full.names = TRUE), copy))
  runs <- env$reportInputs(root, NULL, "^Cohort_Description_.*[.]zip$")
  context <- env$cohortAggregationContext(env$assets)

  # Direct ZIP import, with no other site to contribute.
  copies <- env$cohortWorkbookData(runs[1:2, ], env$assets, context)
  expect_true("Status" %in% names(copies$Gesamtkohorte))
  expect_true("Status" %in% names(copies$SAP_Medianen_MA))
  for (table in list(copies$Standortvergleich, copies$Lieferumfang_Pruefung)) {
    expect_true(all(grepl("Ausgeschlossen – identische ZIP wie B", table[site == "A", status])))
    expect_true(all(grepl("Ausgeschlossen – identische ZIP wie A", table[site == "B", status])))
    expect_setequal(table$archive, runs$path[1:2])
  }
  expect_identical(copies$Standortvergleich[excel_row == 6 & level == "site" & fas == "FAS 1", N], c("15", "15"))

  # The HTML renderer supplies the already extracted deliveries. D reports the
  # same values in a different ZIP and is the only independent contributor.
  reports <- lapply(seq_len(nrow(runs)), function(i) {
    run <- runs[i, ]
    env$renderCohortArchive(run$archive, run$output, NULL, context, run, TRUE)
  })
  tables <- NULL
  env$writeCohortWorkbook <- function(tables_to_write, ...) tables <<- tables_to_write
  env$writeCohortComparison(runs, reports, root, root, context)
  expect_equal(
    tables$Gesamtkohorte[excel_row == 6 & fas == "FAS 1", .(K_expected, K, N)],
    data.table::data.table(K_expected = 3L, K = 1L, N = 15)
  )
  expect_identical(unique(tables$SAP_Medianen_MA$site), "D")
  expect_true(all(is.na(tables$SAP_Medianen_MA$location)))
  html <- readLines(file.path(root, "Standortvergleich.html"), encoding = "UTF-8")
  report <- jsonlite::fromJSON(html[startsWith(html, '{"run":')], simplifyVector = FALSE)
  expect_match(report$deliveries$A$zipExclusion, "identische ZIP wie B")
  expect_match(report$deliveries$B$zipExclusion, "identische ZIP wie A")
  expect_null(report$deliveries$D$zipExclusion)
  expect_setequal(vapply(report$views, function(view) view$selection$site, character(1)), runs$group)
})

test_that("ZIP exclusions name every other copy and ignore unavailable hashes", {
  env <- cohortPoolEnvironment()
  rows <- lapply(c("same", "same", "same", "", "", NA_character_, NA_character_), function(hash) {
    data.table::data.table(delivery_hash = rep(hash, 2L))
  })
  exclusions <- env$cohortZipExclusions(rows, LETTERS[seq_along(rows)])
  expect_setequal(names(exclusions), c("A", "B", "C"))
  expect_match(exclusions[["B"]], "identische ZIP wie A, C")
})
