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
    "INSERT INTO v_encounter VALUES ('a','contact','hospital','class','IMP','p','a','2026-01-01'),('b','contact','ward','class','IMP','p','a','2026-02-01'),('c','contact','ward','class','IMP','p','c','2026-03-01');",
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
    dates <- sheet[COLUMN_NAME == "enc_id", as.character(as.Date(`last value import datetime`))]
    expect_identical(dates, c("2026-01-01", if (scope == "TRUE") "2026-03-01" else "2026-02-01"))
    expect_equal(sheet[COLUMN_NAME == "enc_id", `count per resource_id`], c(1L, if (scope == "TRUE") 2L else 1L))
  }
})
