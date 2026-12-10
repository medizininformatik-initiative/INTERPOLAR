test_that("same-event modifiers span documents without mixing different timestamps", {
  rows <- data.table::rbindlist(list(consentDocumentFixture(), consentProvisionFixture("45", consent_id = "modifier")))
  calculate <- function(rows) calculateBroadConsentPatient(rows, NULL, as.Date("2026-09-08"))
  expect_equal(calculate(rows)$periods$start, as.Date("1900-01-01"))
  rows$declared_at[3] <- rows$declared_at[3] + 1
  expect_equal(calculate(rows)$periods$start, as.Date("2020-01-01"))
  rows$declared_at[3] <- NA
  expect_identical(calculate(rows)$reason, "missing_consent_declaration_time")
})

levelOneConsentFixture <- function(start = NA_character_, end = NA_character_,
  declared_at = "2023-01-01 12:00:00") {
  row <- consentProvisionFixture("6", "deny", start, end, "root", declared_at)
  row$system <- NA_character_
  row$code <- NA_character_
  row$level <- 1L
  row
}

test_that("level-one-only events revoke permissions and record virtual denies", {
  initial <- consentDocumentFixture()
  initial$level <- 2L
  calculate <- function(rows) calculateBroadConsentPatient(rows, NULL, as.Date("2026-09-08"))
  rows <- data.table::rbindlist(list(initial, levelOneConsentFixture()))
  result <- calculate(rows)
  expect_false(result$included)
  expect_identical(result$reason, "no_current_usage_permission")
  expect_equal(sum(result$changes$action == "level_one_deny_applied"), 4L)
  expect_true("retrospective_history_reset" %in% result$changes$action)
  expect_true(all(is.infinite(result$changes$end[result$changes$action == "level_one_deny_applied"])))

  renewal <- consentDocumentFixture("renewal", "2024-01-01 12:00:00")
  renewal$level <- 2L
  renewed <- calculate(data.table::rbindlist(list(rows, renewal)))
  expect_true(renewed$included)
  expect_equal(renewed$periods$start, as.Date("2020-01-01"))

  # A finite root period limits usage denial, while the retro deny resets history.
  finite <- calculate(data.table::rbindlist(list(initial, levelOneConsentFixture("2023-01-01", "2023-12-31"))))
  expect_identical(finite$reason, "no_permitted_data_period")
})

test_that("level-one fallback applies only to events without any child provision", {
  rows <- consentDocumentFixture()
  rows$level <- 2L
  root <- levelOneConsentFixture(declared_at = "2020-01-01 12:00:00")
  result <- calculateBroadConsentPatient(data.table::rbindlist(list(rows, root)), NULL, as.Date("2026-09-08"))
  expect_true(result$included)
  expect_false("level_one_deny_applied" %in% result$changes$action)
  root$end <- as.Date("2030-01-01")
  root$declared_at <- as.POSIXct("2023-01-01", tz = "UTC")
  expect_identical(calculateBroadConsentPatient(
    data.table::rbindlist(list(rows, root)), NULL,
    as.Date("2026-09-08")
  )$reason, "invalid_level_one_provision")
})

test_that("source adapter distinguishes root-only resources and retains root periods", {
  rows <- broadConsentSnapshotFixtureTables()$consent
  child_columns <- grep("^cons_provision_provision_", names(rows), value = TRUE)
  for (column in child_columns) rows[[column]][1] <- NA
  rows$cons_provision_type <- "deny"
  rows$cons_provision_period_start <- as.POSIXct("2023-01-01", tz = "UTC")
  rows$cons_provision_period_end <- as.POSIXct("2024-01-01", tz = "UTC")
  result <- readBroadConsentProvisions(rows)
  expect_identical(result$level, c(1L, 2L))
  expect_equal(result$start[1], as.Date("2023-01-01"))
  expect_equal(result$end[1], as.Date("2024-01-01"))
  expect_identical(result$type[1], "deny")
})

test_that("database selection evaluates root-only and split-document events", {
  connection <- getOption("interpolar.test.postgres_connection")
  skip_if(is.null(connection), "An isolated PostgreSQL test connection was not supplied.")
  schema <- basename(tempfile("bc_events_"))
  snapshotEnsureSchema(connection, schema)
  on.exit(DBI::dbExecute(connection, paste0("DROP SCHEMA ", DBI::dbQuoteIdentifier(connection, schema), " CASCADE")))
  tables <- writeBroadConsentSnapshotFixture(connection, schema)
  relation <- snapshotQualifiedName(connection, "consent", schema)
  DBI::dbExecute(connection, paste0("UPDATE ", relation, " SET cons_id = 'separate' WHERE consent_id = 2"))
  review <- newBroadConsentReview(tempfile(), as.Date("2026-09-08"), schema, TRUE)
  on.exit(unlink(review$directory, recursive = TRUE), add = TRUE)
  selected <- prepareBroadConsentSelection(connection, schema, as.Date("2026-09-08"), 1L, review)
  expect_equal(DBI::dbReadTable(connection, selected$table_name)$patient_id, "p1")
  DBI::dbRemoveTable(connection, selected$table_name)

  root <- tables$consent[1, ]
  root$cons_id <- "root"
  root$consent_id <- 3L
  root$cons_datetime <- as.POSIXct("2026-04-01", tz = "UTC")
  for (column in grep("^cons_provision_provision_", names(root), value = TRUE)) root[[column]][] <- NA
  root$cons_provision_period_start[] <- NA
  root$cons_provision_period_end[] <- NA
  DBI::dbAppendTable(connection, DBI::Id(schema = schema, table = "consent"), root)
  review <- newBroadConsentReview(tempfile(), as.Date("2026-09-08"), schema, TRUE)
  on.exit(unlink(review$directory, recursive = TRUE), add = TRUE)
  selected <- prepareBroadConsentSelection(connection, schema, as.Date("2026-09-08"), 1L, review)
  expect_equal(nrow(DBI::dbReadTable(connection, selected$table_name)), 0L)
  expect_true("no_current_usage_permission" %in% selected$summary$reason)
  changes <- data.table::fread(file.path(review$directory, "changes.csv"))
  expect_equal(sum(changes$action == "level_one_deny_applied"), 4L)
  DBI::dbRemoveTable(connection, selected$table_name)
})
