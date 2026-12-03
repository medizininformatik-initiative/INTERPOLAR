test_that("the resource loader queries Patient by bare ID and linked resources by reference", {
  testthat::local_mocked_bindings(
    dbGetReadOnlyQuery = function(query, lock_id) query,
    .package = "etlutils"
  )
  patient_query <- getResourcesFromDB("Patient", c("pat_id", "pat_gender"), c("p1", "Patient/p2"))
  expect_match(patient_query, "WHERE pat_id IN ('p1', 'p2')", fixed = TRUE)
  prefixes <- c(
    Encounter = "enc", Condition = "con", Observation = "obs", Procedure = "proc",
    MedicationRequest = "medreq", MedicationAdministration = "medadm", MedicationStatement = "medstat"
  )
  for (resource in names(prefixes)) {
    prefix <- prefixes[[resource]]
    query <- getResourcesFromDB(resource, paste0(prefix, "_id"), c("p1", "Patient/p2"))
    expect_match(query, paste0("WHERE ", prefix, "_patient_ref IN ('Patient/p1', 'Patient/p2')"), fixed = TRUE)
  }
})

test_that("MRP procedure queries exclude not-done and retain missing statuses", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  testthat::local_mocked_bindings(
    dbGetReadOnlyQuery = function(query, lock_id) {
      expect_match(
        query,
        "proc_status IS NULL OR proc_status NOT IN ('not-done', 'entered-in-error')",
        fixed = TRUE
      )
      data.table::data.table(
        proc_id = "dated-procedure",
        proc_performeddatetime = time,
        proc_performedperiod_start = as.POSIXct(NA),
        proc_performedperiod_end = as.POSIXct(NA)
      )
    },
    .package = "etlutils"
  )
  expect_equal(getProceduresFromDB("p")$start_datetime, time)
})

test_that("statement and laboratory queries retain missing statuses and exclude the specified codes", {
  testthat::local_mocked_bindings(
    dbGetReadOnlyQuery = function(query, lock_id) stop(query, call. = FALSE),
    .package = "etlutils"
  )
  expect_error(
    getMedicationStatementsFromDB("p"),
    "medstat_status IS NULL OR medstat_status NOT IN ('not-taken', 'entered-in-error')",
    fixed = TRUE
  )
  expect_error(
    getObservationsFromDB("p"),
    "obs_status IS NULL OR obs_status NOT IN ('registered', 'cancelled', 'entered-in-error')",
    fixed = TRUE
  )
})
