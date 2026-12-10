test_that("global numeric and datetime statistics require five filled resources in the selected level", {
  fixture <- codeSummaryFixture()
  fixture$extra_sql <- c(
    "CREATE TEMP TABLE levels (id text, level text, amount numeric, measured timestamp);",
    "INSERT INTO levels SELECT n::text, 'small', n, date '2026-01-01' + n FROM generate_series(1,4) n;",
    "INSERT INTO levels SELECT * FROM levels;",
    "INSERT INTO levels VALUES ('empty', 'small', NULL, NULL);",
    "INSERT INTO levels SELECT n::text, 'large', 12, timestamp '2026-02-01' FROM generate_series(1,5) n;"
  )
  metadata <- data.table::data.table(
    VIEW_SCHEMA = "pg_temp", VIEW_NAME = "levels", TABLE_NAME = "levels",
    COLUMN_NAME = c("id", "amount", "measured")
  )
  for (type in c("numeric", "datetime")) {
    column <- if (type == "numeric") "amount" else "measured"
    for (level in c("small", "large")) {
      query <- buildStatisticValueSummaryQuery(metadata, column, type, "id",
        row_filter_condition = paste("level =", quoteSqlString(level))
      )
      result <- runCodeSummaryFixtureQuery(fixture, query$query)
      data.table::setnames(result, query$alias_map$result_column)
      statistics <- c("MIN", "MAX", "AVG", "MEDIAN", "Q1", "Q3", "SE")
      expect_identical(all(is.na(result[, ..statistics])), level == "small")
      expect_identical(all(!is.na(result[, ..statistics])), level == "large")
      expect_equal(result$EMPTY, as.integer(level == "small"))
      expect_equal(result$DISTINCT_VALUES, if (level == "small") 4L else 1L)
    }
  }
})

test_that("Encounter detail dates intersect contact level and case scope", {
  fixture <- codeSummaryFixture()
  config <- fixture$config
  config$include_value_datetime_columns <- TRUE
  detail <- list(
    table_name = "encounter", sheet_name = "FHIR Encounter",
    row_group_system_column = "enc_type_system", row_group_system = "contact",
    row_group_value_column = "enc_type_code", row_group_values = c(Hospital = "hospital", Ward = "ward"),
    count_group_system_column = "enc_class_system", count_group_system = "class",
    count_group_value_column = "enc_class_code", count_group_values = c(IMP = "IMP"),
    count_group_count_columns = c(IMP = "count class IMP")
  )
  fixture$extra_sql <- c(
    "CREATE TEMP TABLE v_encounter (enc_id text, enc_type_system text, enc_type_code text, enc_class_system text, enc_class_code text, enc_patient_ref text, enc_main_encounter_calculated_ref text, input_datetime timestamp);",
    # Five ward contacts qualify globally, but only four belong to the selected case.
    "INSERT INTO v_encounter SELECT 'w'||n, 'contact','ward','class','IMP','p', CASE WHEN n<=4 THEN 'a' ELSE 'outside' END, timestamp '2026-02-01' + (n-1) * interval '1 day' FROM generate_series(1,5) n;",
    # The other contact level must not extend the ward's historical time range.
    "INSERT INTO v_encounter SELECT 'h'||n, 'contact','hospital','class','IMP','p','a', timestamp '2026-01-01' + (n-1) * interval '1 day' FROM generate_series(1,5) n;",
    "CREATE TEMP VIEW v_encounter_last_version AS SELECT * FROM v_encounter;"
  )
  columns <- c(
    "enc_id", "enc_type_system", "enc_type_code", "enc_class_system", "enc_class_code",
    "enc_patient_ref", "enc_main_encounter_calculated_ref", "input_datetime"
  )
  metadata <- data.table::data.table(
    TABLE_FAMILY = "FHIR", VIEW_SCHEMA = "pg_temp", VIEW_NAME = "v_encounter_last_version",
    TABLE_NAME = "encounter", COLUMN_NAME = columns, COLUMN_DESCRIPTION = columns,
    ORDINAL_POSITION = seq_along(columns), DATA_TYPE = c(rep("text", 7), "timestamp without time zone")
  )
  history <- data.table::copy(metadata)[, VIEW_NAME := "v_encounter"]
  run_query <- function(query, lock_id = NULL) {
    rows <- runCodeSummaryFixtureQuery(fixture, query)
    for (column in grep("^(first|last)_value_datetime_", names(rows), value = TRUE)) {
      rows[, (column) := as.POSIXct(get(column), tz = "UTC")]
    }
    rows
  }
  result <- calculateCounts(metadata, config, query_fun = run_query, history_metadata = history)
  for (scope in c("TRUE", "enc_main_encounter_calculated_ref = 'a'")) {
    sheet <- createResourceDetailSheet(metadata, result, config, detail, run_query, scope, history)
    first_dates <- sheet[COLUMN_NAME == "enc_id", as.character(as.Date(`first value import datetime`))]
    last_dates <- sheet[COLUMN_NAME == "enc_id", as.character(as.Date(`last value import datetime`))]
    expect_identical(first_dates, c("2026-01-01", if (scope == "TRUE") "2026-02-01" else NA_character_))
    expect_identical(last_dates, c("2026-01-05", if (scope == "TRUE") "2026-02-05" else NA_character_))
    expect_equal(sheet[COLUMN_NAME == "enc_id", `count per resource_id`], c(5L, if (scope == "TRUE") 5L else 4L))
  }
})

test_that("workbook time ranges require five contributing IDs for each source and field", {
  fixture <- codeSummaryFixture()
  config <- fixture$config
  config$include_value_datetime_columns <- TRUE
  fixture$extra_sql <- c(
    "CREATE TEMP TABLE v_observation (obs_id text, obs_zero text, obs_one text, obs_four text, obs_five text, input_datetime timestamp, obs_meta_lastupdated timestamp);",
    "INSERT INTO v_observation SELECT n::text, NULL, CASE WHEN n=1 THEN 'x' END, CASE WHEN n<=4 THEN 'x' END, 'x', timestamp '2026-01-01' + n * interval '1 day', CASE WHEN n<=4 THEN timestamp '2026-01-01' END FROM generate_series(1,5) n;",
    "INSERT INTO v_observation SELECT * FROM v_observation WHERE obs_id='1';",
    "INSERT INTO v_observation SELECT '', obs_zero, obs_one, obs_four, obs_five, input_datetime, obs_meta_lastupdated FROM v_observation WHERE obs_id='1';",
    "CREATE TEMP VIEW v_observation_last_version AS SELECT DISTINCT * FROM v_observation;"
  )
  columns <- c("obs_id", "obs_zero", "obs_one", "obs_four", "obs_five", "input_datetime", "obs_meta_lastupdated")
  metadata <- data.table::data.table(
    TABLE_FAMILY = "FHIR", VIEW_SCHEMA = "pg_temp", VIEW_NAME = "v_observation_last_version",
    TABLE_NAME = "observation", COLUMN_NAME = columns, COLUMN_DESCRIPTION = columns, ORDINAL_POSITION = seq_along(columns),
    DATA_TYPE = c(rep("text", 5), rep("timestamp without time zone", 2))
  )
  history <- data.table::copy(metadata)[, VIEW_NAME := "v_observation"]
  query <- function(query, lock_id = NULL) {
    rows <- runCodeSummaryFixtureQuery(fixture, query)
    for (column in grep("^(first|last)_value_datetime_", names(rows), value = TRUE)) {
      rows[, (column) := as.POSIXct(get(column), tz = "UTC", origin = "1970-01-01")]
    }
    rows
  }
  result <- calculateCounts(metadata, config, query_fun = query, history_metadata = history)
  rlang::local_bindings(MODULE_DIRS = list(global_dir = withr::local_tempdir()), .env = .GlobalEnv)
  path <- writeExcelFile(list(FHIR = result), "ranges")
  sheet <- openxlsx::read.xlsx(path, check.names = FALSE, sep.names = " ")
  rows <- match(c("obs_zero", "obs_one", "obs_four", "obs_five"), sheet$COLUMN_NAME)
  for (column in c("first value import datetime", "last value import datetime")) {
    expect_identical(is.na(sheet[[column]][rows]), c(TRUE, TRUE, TRUE, FALSE))
  }
  expect_true(all(is.na(sheet[["last value meta last updated"]][rows])))
})

test_that("written Encounter summaries select both contact type code and system", {
  fixture <- codeSummaryFixture()
  config <- fixture$config
  config$resource_detail_sheets <- list(list(
    table_name = "encounter", row_group_system_column = "enc_type_system",
    row_group_value_column = "enc_type_code", row_group_system = "contact", row_group_values = c(Hospital = "hospital")
  ))
  fixture$extra_sql <- c(
    "CREATE TEMP TABLE encounters (enc_id text, enc_type_system text, enc_type_code text, amount numeric);",
    "INSERT INTO encounters SELECT n::text, 'contact','hospital',10 FROM generate_series(1,5) n;",
    "INSERT INTO encounters VALUES ('foreign','other','hospital',70);"
  )
  columns <- c("enc_id", "enc_type_system", "enc_type_code", "amount")
  metadata <- data.table::data.table(
    TABLE_FAMILY = "FHIR", VIEW_SCHEMA = "pg_temp", VIEW_NAME = "encounters", TABLE_NAME = "encounter",
    COLUMN_NAME = columns, COLUMN_DESCRIPTION = columns, ORDINAL_POSITION = seq_along(columns), DATA_TYPE = c("text", "text", "text", "numeric")
  )
  reports <- createValueSummaryReports(metadata, config, function(query, lock_id) runCodeSummaryFixtureQuery(fixture, query))
  paths <- writeGlobalValueSummaryFiles(reports, file.path(withr::local_tempdir(), "summaries"))
  averages <- vapply(paths, function(path) data.table::fread(path)[COLUMN_NAME == "amount", as.numeric(AVG)], numeric(1))
  expect_equal(unname(averages), c(20, 10))
  expect_identical(basename(paths), c("encounter.csv", "encounter_hospital.csv"))
})
