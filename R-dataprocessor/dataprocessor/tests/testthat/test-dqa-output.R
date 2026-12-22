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
    global <- file.path(dirs$global_dir, "reports", basename(project))
    dir.create(global, recursive = TRUE)
    openxlsx::write.xlsx(list(FHIR = data.frame(TABLE_NAME = "observation", COLUMN_NAME = "obs_id")), file.path(global, "Count.xlsx"))
    writeMember(dirs$global_dir, "Value_Summary/FHIR/observation.csv", c(
      "COLUMN_NAME,VALUE_TYPE,VALUE_COUNTS,MIN,Q1,MEDIAN,Q3,MAX,AVG,SE",
      "obs_valuequantity_value,numeric,10: 10; 20: 10,10,10,15,20,20,15,1"
    ))
    code <- "Code_Summary/Codes/Observation_all.csv"
    if (enabled) {
      writeMember(dirs$global_dir, code, "<5")
      writeMember(dirs$local_dir, code, "1")
    }
    context <- "2026-12-08_12-00-00_toolchain-2.2.2_regular"
    hooks$publish(dirs, NULL, context)
    archive <- paste0("DQA_", context, ".zip")
    pages <- list.files(file.path(dirs$local_dir, "reports", "database_quality_analysis"), pattern = "[.]html$")
    expect_setequal(pages, paste0("DQA_", context, c(".html", "_statistics.html")))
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
  values <- data.table::data.table(COLUMN_NAME = letters[1:7], VALUE_TYPE = "text", DISTINCT_VALUES = counts, EMPTY = rev(counts), MIN = counts)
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

test_that("DQA separates masked values, aggregates visible bins and tests quartile order", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  fixture <- data.table::data.table(
    site = c("A", "B", "A", "B"), domain = "FHIR", resource = "observation",
    element = c(rep("obs_valuequantity_value", 2), "pat_birthdate", "obs_id"),
    value_type = "numeric", distinct_values = "2", empty = "0", source_file = "test.zip", member = "observation.csv",
    min = "10", max = "20", avg = "15", median = c("15", "25", "15", "15"), q1 = "10", q3 = "20", se = "1", sd = "",
    value_counts = c("10: 10; 20: 10", "10: 20; 20: 10", "protected: 10", "identifier: 10")
  )
  result <- env$dqaDistributions(fixture, list(ranges = list()))
  expect_equal(result$rows$order, c("unauffällig", "Widerspruch"))
  expect_equal(result$rows$iqr_low[1], -5)
  expect_equal(sum(result$bins$count), 50)
  expect_equal(nrow(result$bins), 40)
  expect_equal(env$poolDqaValues(result$elements, result$values)$published_count, c(30, 20))
  expect_false(any(result$values$value %in% c("protected", "identifier")))
  # Fields are checked using the same R4 values and dates in either view.
  checks <- data.table::data.table(
    site = "A", domain = "FHIR", resource = "observation", element = c("obs_status", "obs_issued", "obs_code", "obs_test"),
    value_type = c("text", "datetime", "text", "text"), data_type = "text",
    snapshot = "2026-03-01T10:00:00Z", distinct_values = "2", empty = "0",
    min = "", max = c("", "2100-01-01", "", ""), avg = "", median = "", q1 = "", q3 = "", se = "", sd = "",
    value_counts = c("final: 10; invalid: 6", "", "'rare': <5; 'other': 10", "broken")
  )
  review <- env$dqaDistributions(checks, list(ranges = list()))
  expect_identical(review$rows$reference[1:2], c("Prüfhinweis", "Prüfhinweis"))
  expect_equal(review$rows$visible_outside_count[1], 6)
  expect_false("rare" %in% review$values$value)
  expect_true(is.na(review$rows$reported_value_count_sum[3]))
  expect_match(review$rows$invalid_statistics[4], "Häufigkeiten")
  expect_true(is.na(env$parseDqaDistribution("Other (count < 5): <5", "field")$count))
})

test_that("a newer partial DQA run cannot inherit an older site's values", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  root <- tempfile()
  on.exit(unlink(root, recursive = TRUE))
  dir.create(file.path(root, "A", "nested"), recursive = TRUE)
  dir.create(file.path(root, "B"))
  old <- file.path(root, "A", "DQA_2026-01-01_00-00-00.zip")
  writeLines("damaged", old)
  xlsx <- file.path(root, "Count_Summary_regular.xlsx")
  openxlsx::write.xlsx(list(FHIR = data.frame(TABLE_NAME = "example", COLUMN_NAME = "test")), xlsx)
  for (folder in c("A/nested", "B")) {
    zip::zipr(file.path(root, folder, "DQA_2026-02-01_00-00-00.zip"), xlsx)
  }
  extracted <- file.path(root, "A", "extracted")
  dir.create(extracted)
  expect_true(file.rename(xlsx, file.path(extracted, basename(xlsx))))
  expect_true(file.copy(old, extracted))
  env$renderDqa(extracted)
  expect_true(all(file.exists(file.path(extracted, c("DQA.html", "DQA_statistics.html")))))
  target <- file.path(root, "reports")
  env$renderDqa(root, target)
  expect_true(all(file.exists(file.path(target, c("DQA.html", "DQA_statistics.html")))))
  runs <- env$reportInputs(root, NULL, "^DQA_.*[.]zip$")
  expect_true(all(file.exists(file.path(target, sub("[.]zip$", ".html", runs$path)))))
  data <- env$buildDqaData(runs, env$dqaReference(assets))
  expect_equal(data$descriptive$profiles$site, c("A", "B"))
  expect_length(data$descriptive$values, 0)
  expect_length(data$statistics$rows, 0)
  expect_error(env$readDqaRun(env$reportInputs(old, NULL, "", "--latest")))
})

test_that("a header-only Value delivery remains empty and an absent count column stays unknown", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  root <- tempfile()
  on.exit(unlink(root, recursive = TRUE))
  dir.create(file.path(root, "Value_Summary", "FHIR"), recursive = TRUE)
  member <- "Value_Summary/FHIR/FHIR_Value_Summary.csv"
  writeLines("COLUMN_NAME,VALUE_TYPE,VALUE_COUNTS", file.path(root, member))
  expect_equal(nrow(env$readDqaValues(root, member)), 0)
  counts <- data.frame(TABLE_NAME = "example", COLUMN_NAME = "example_id", USED_AS_GROUPING_FOR = "count per resource_id")
  workbook <- file.path(root, "Database_Quality_Analysis_Count_Summary_test.xlsx")
  openxlsx::write.xlsx(list(FHIR = counts), workbook)
  expect_true(is.na(env$readDqaCounts(workbook)$resource_count))
  zip::zip(file.path(root, "DQA_test.zip"), files = c(member, basename(workbook)), root = root, mode = "mirror")
  runs <- env$reportInputs(root, NULL, "^DQA_.*[.]zip$", "--latest")
  data <- env$buildDqaData(runs, env$dqaReference(assets))
  expect_equal(data$descriptive$sources[kind == "values", status], "Leer")
  expect_length(data$statistics$rows, 0)
})

test_that("DQA builds the tree and counts calculated references from the same Table Description", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  ref <- env$dqaReference(assets)
  fields <- c("obs_id", "obs_encounter_ref", "obs_encounter_calculated_ref", "obs_identifier_start", "old_column")
  counts <- data.table::data.table(
    site = "A", sheet = "FHIR", resource = "observation", element = fields,
    resource_count = c(100, 95, 82, 45, 50), resource_denominator = 100, base_element = "obs_id",
    source_file = "test.xlsx", snapshot = "test", COLUMN_DESCRIPTION = NA_character_
  )
  profiles <- env$dqaProfiles(counts, ref)
  expect_identical(profiles$fhir_path[3], "Observation.encounter.calculated_ref")
  density <- env$dqaDensity(profiles)
  expect_equal(density$eligible_fields, 2)
  expect_equal(density$mean_filled_fields, 1.77)
  profiles[3, resource_count := NA_real_]
  expect_equal(env$dqaDensity(profiles)$unassessed_fields, 1)

  tree <- env$dqaResourceTree(ref, "observation", fields)
  child <- function(node, key) node$children[[match(key, vapply(node$children, `[[`, character(1), "key"))]]
  expect_identical(child(child(tree, "encounter"), "calculated_ref")$fields, list(fields[3]))
  expect_identical(child(tree, "old_column")$fields, list("old_column"))
  expect_identical(child(tree, "status")$fields, list("obs_status"))
  expect_identical(ref$fields[element == "cons_category_code", fhir_path], "Consent.category.coding.code")
  expect_equal(ref$ranges$fall_gewicht_aktuell[[1]], 0.1)

  counts[, `:=`(
    resource = "fall_fe", sheet = "Frontend", element = c("fall_bmi", "fall_age_at_admission", fields[3:5]),
    COLUMN_DESCRIPTION = c("BMI im Export", rep(NA_character_, 4))
  )]
  labels <- env$dqaProfiles(counts, ref)
  expect_identical(labels$COLUMN_DESCRIPTION[1], "BMI im Export")
  expect_match(labels$COLUMN_DESCRIPTION[2], "Alter")
  expect_identical(labels$description_source[1:2], c("Export", "Tabellenbeschreibung"))
})

test_that("a single DQA ZIP with an empty description column receives frontend labels without warnings", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  root <- tempfile()
  dir.create(root)
  on.exit(unlink(root, recursive = TRUE))
  counts <- data.frame(TABLE_NAME = "fall_fe", COLUMN_NAME = c("fall_bmi", "fall_groesse"), COLUMN_DESCRIPTION = NA_real_)
  workbook <- file.path(root, "Count_Summary_regular.xlsx")
  openxlsx::write.xlsx(list(Frontend = counts), workbook)
  archive <- file.path(root, "DQA_test.zip")
  zip::zipr(archive, workbook)

  run <- env$reportInputs(archive, NULL, "^DQA_.*[.]zip$")
  expect_no_warning(data <- env$buildDqaData(run, env$dqaReference(assets)))
  expect_identical(data$descriptive$profiles$COLUMN_DESCRIPTION, c("BMI", "Größe"))
})

test_that("DQA retains published counts and bounds missing categories within Other", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  distributions <- function(counts) {
    fixture <- data.table::data.table(
      site = LETTERS[seq_along(counts)], domain = "FHIR", resource = "patient", element = "pat_gender",
      value_type = "text", distinct_values = "2", empty = "0", min = "", max = "", avg = "",
      median = "", q1 = "", q3 = "", se = "", sd = "", value_counts = counts
    )
    env$dqaDistributions(fixture, list(ranges = list()))
  }
  pool <- function(counts) {
    result <- distributions(counts)
    env$poolDqaValues(result$elements, result$values)[value == "male"]
  }
  masked <- "male: 100; Other (count < 5): <5"
  expect_equal(pool(masked)$published_count, 100)
  row <- pool(c(masked, "male: 10", "", "broken", "male: 0"))
  expect_equal(row$published_count, 110)
  expect_equal(row$contributing_sites, 2)
  expect_equal(row$share_lower, 110 / 114)
  expect_equal(row$share_upper, 110 / 111)
  a <- "male: 100; female: 100"
  row <- pool(c(a, "female: 100; Other (count < 5): <5"))
  expect_equal(row$count_upper, 104)
  expect_equal(row$share_lower, 100 / 304)
  expect_equal(row$share_upper, 104 / 304)
  expect_equal(row$site_share_median, .25)
  expect_equal(row$site_share_median_upper, (.5 + 4 / 104) / 2)
  expect_equal(row$site_share_q1_upper, .25 * .5 + .75 * 4 / 104)
  expect_equal(row$site_share_q3, .375)
  expect_equal(row$site_share_min, 0)
  expect_equal(row$site_share_max_upper, .5)
  expect_equal(row$exact_sites, 1)
  row <- pool(c(a, "female: 100; Other (count < 5): 12"))
  expect_equal(row$share_upper, 104 / 312)
  expect_equal(row$share_lower, 100 / 312)
  row <- pool(c(rep(a, 2), rep("female: 10", 8)))
  expect_equal(row$site_share_median_upper, 0)
  expect_equal(row$exact_sites, 10)
  review <- distributions(c(masked, "unknown: 40; Other (count < 5): <5", "male: 10; Other (count < 5): <5", "a: <5; b: <5"))
  expect_equal(review$rows$total_lower, c(101, 41, 11, 2))
  expect_equal(review$rows$total_upper, c(104, 44, 14, 8))
  expect_equal(review$rows$noninformative_share[2], 40 / 44)
  expect_equal(review$rows$noninformative_upper[2], 40 / 41)
  expect_match(review$rows$categorical_dominance[1], "Dominante Kategorie")
  expect_match(review$rows$categorical_dominance[2], "unklar")
  expect_match(review$rows$categorical_dominance[3], "Kein Dominanzhinweis")
  expect_false(any(review$values$value %in% c("a", "b")))
})

test_that("DQA compares calendar days in Berlin for UTC snapshots and zoned maxima", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  fixture <- data.table::data.table(
    site = LETTERS[1:7], domain = "FHIR", resource = "observation", element = "obs_issued",
    value_type = "datetime", data_type = c("date", "timestamptz", "timestamp with time zone", "timestamp without time zone", "text", "text", "time"),
    snapshot = "2026-07-14T23:00:00Z", distinct_values = "1", empty = "0", min = "",
    max = c(
      "2026-07-15", "2026-07-15 12:00:00", "2026-07-15 22:30:00", "2026-07-15 22:30:00",
      "2026-07-16T00:30:00+05:00", "2026-07-15T22:30:00Z", "23:00:00"
    ),
    avg = "", median = "", q1 = "", q3 = "", se = "", sd = "", value_counts = ""
  )
  result <- env$dqaDistributions(fixture, list(ranges = list()))
  expect_equal(result$rows$reference, c("unauffällig", "unauffällig", "Prüfhinweis", "unauffällig", "unauffällig", "Prüfhinweis", "nicht prüfbar"))
  expect_equal(env$dqaBerlinDay("2026-12-31T23:30:00Z"), "2027-01-01")
})

test_that("both DQA pages distinguish masked counts, zeros and unknown shares", {
  skip_if_not(nzchar(Sys.which("node")))
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  script <- tempfile(fileext = ".js")
  on.exit(unlink(script))
  writeLines(c(
    readLines(file.path(assets, "dqa-intervals.js")),
    "const assert=require('node:assert/strict'), fmt=String;",
    "const counts=(...values)=>countLabel(categoryRows(values.map((count,i)=>({site:String(i),value:'Other',count})),false)[0]);",
    "assert.equal(counts(0),'0');",
    "assert.equal(counts(null),'<5');",
    "assert.equal(counts(null,null),'2–8');",
    "assert.equal(counts(10,null),'11–14');",
    "assert.equal(shareLabel(null,null),'n. b.');",
    "assert.equal(shareLabel(0,0),'0,0 %');",
    "assert.equal(shareLabel(.54993,.55001),'≈ 55,0 %');",
    "assert.equal(shareLabel(.5,.55),'50,0–55,0 %');"
  ), script)
  expect_equal(system2("node", shQuote(script)), 0L)
})

test_that("DQA site collections select direct deliveries per site and population", {
  assets <- testthat::test_path("../../../submodules/manual_start/Database_Quality_Analysis/R-Database_Quality_Analysis/inst/extdata")
  env <- new.env(parent = baseenv())
  sys.source(file.path(assets, "render-dqa.R"), env)
  env$loadDqaRenderer(assets, env)
  root <- tempfile()
  on.exit(unlink(root, recursive = TRUE))
  folder <- "Database_Quality_Analysis"
  for (dir in c("A/Archiv", "B/Test", "C/Archiv", "A/Database_Quality_Analysis/Archiv")) {
    dir.create(file.path(root, dir), recursive = TRUE)
    file.create(file.path(root, dir, "DQA_2026_11_27.zip"))
  }
  dir.create(file.path(root, "B", folder))
  expect_error(env$renderDqa(root), "No matching result ZIPs")
  latest <- "DQA_2026-12-10_10-00-00_pseud.zip"
  broad <- "DQA_2026-12-10_10-00-00_pseud_broad_consent.zip"
  file.create(file.path(root, "A", folder, c(latest, broad, "DQA_2026-12-01_10-00-00_pseud.zip")))
  file.create(file.path(root, "B", folder, latest))

  # Capture the actual selection without building HTML for empty test ZIPs.
  selected <- list()
  env$dqaReference <- function(directory) NULL
  env$renderDqaRuns <- function(runs, mode, destination, ref) {
    selected[[basename(destination)]] <<- runs
  }
  env$renderDqa(root, file.path(root, "reports"))
  expect_equal(selected$Regulaer$path, file.path(c("A", "B"), folder, latest))
  expect_equal(selected$BroadConsent$path, file.path("A", folder, broad))
  env$renderDqa(root, file.path(root, "all"), "--all")
  expect_equal(nrow(selected$all), 4L)
})
