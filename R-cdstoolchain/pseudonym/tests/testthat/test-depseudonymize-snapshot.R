connectDepseudonymizationTest <- function() DBI::dbConnect(RPostgres::Postgres(),
  host = "127.0.0.1",
  port = as.integer(Sys.getenv("INTERPOLAR_DEPSEUD_TEST_PORT")),
  dbname = "postgres", user = "postgres", password = "synthetic-test"
)

test_that("block matching reuses hashing and preserves reference prefixes", {
  rules <- data.table::data.table(
    COLUMN_NAME = "ref", FHIR_EXPRESSION = "subject/reference",
    PSEUDONYMIZATION_RULE = "cryptoHash(8)"
  )
  rows <- data.table::data.table(ref = c("Patient/a", "Patient/b", "Patient/a", NA))
  query <- pseudonymizationHashReference("Patient/a", max_length = 8L)
  result <- matchSnapshotPseudonym(rows, "ref", rules, rules, query)
  expect_equal(result$ref, c("Patient/a", "Patient/a"))
  expect_equal(nrow(matchSnapshotPseudonym(rows, "ref", rules, rules, "absent")), 0L)
})

test_that("conditional hash matching uses the original row context", {
  rules <- data.table::data.table(
    COLUMN_NAME = c("ref", "system"),
    FHIR_EXPRESSION = c("subject/reference", "subject/system"),
    PSEUDONYMIZATION_RULE = c('cryptoHash(system == "allowed")', "keep")
  )
  rows <- data.table::data.table(ref = c("Patient/a", "Patient/a"), system = c("allowed", "other"))
  selected <- rules[1L, ]
  query <- applyPseudonymizationRuleToVector("Patient/a", "cryptoHash", fhir_expression = "subject/reference")
  result <- matchSnapshotPseudonym(rows, "ref", selected, rules, query)
  expect_equal(result$system, "allowed")
})

test_that("database search is read-only and distinguishes values from versions", {
  skip_if_not(nzchar(Sys.getenv("INTERPOLAR_DEPSEUD_TEST_PORT")))
  connection <- connectDepseudonymizationTest()
  pseudo <- connectDepseudonymizationTest()
  on.exit(DBI::dbDisconnect(connection))
  on.exit(DBI::dbDisconnect(pseudo), add = TRUE)
  DBI::dbExecute(pseudo, "CREATE SCHEMA depseud_pseudo")
  on.exit(DBI::dbExecute(pseudo, "DROP SCHEMA depseud_pseudo CASCADE"), add = TRUE, after = FALSE)
  createSnapshotVersionView(pseudo, "test",
    view_schema = "depseud_pseudo",
    database_content_type = "pseudonymized_snapshot"
  )
  writePseudo <- function(name, rows) {
    DBI::dbWriteTable(pseudo, DBI::Id(schema = "depseud_pseudo", table = paste0("v_", name)), rows, overwrite = TRUE)
  }
  DBI::dbExecute(connection, "CREATE SCHEMA depseud_test")
  on.exit(DBI::dbExecute(connection, "DROP SCHEMA depseud_test CASCADE"), add = TRUE, after = FALSE)
  DBI::dbExecute(connection, paste0(
    "CREATE VIEW depseud_test.v_db_parameter AS ",
    "SELECT 'release_version'::text parameter_name, 'test'::text parameter_value"
  ))
  DBI::dbExecute(connection, "CREATE TABLE depseud_test.v_patient (pat_id text, patient_id serial primary key)")
  DBI::dbExecute(connection, "INSERT INTO depseud_test.v_patient VALUES ('a'), ('a'), ('b')")
  rules <- data.table::data.table(
    SOURCE = "fhir", SOURCE_TYPE = "table_description",
    TABLE_OR_RESOURCE = "patient", RESOURCE = "Patient", COLUMN_NAME = "pat_id",
    FHIR_EXPRESSION = "id", PSEUDONYMIZATION_RULE = "cryptoHash(1)"
  )
  search <- function(query, rule = rules) depseudonymizeSnapshotValue(
    connection, query, "patient", "pat_id",
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo", rules = rule, chunk_size = 1L
  )
  writePseudo("patient", data.frame(patient_id = c(2L, 1L), pat_id = pseudonymizationHash(c("a", "a"), 1L)))
  # The raw table also contains b, but its ID is outside the supplied snapshot.
  expect_equal(search(pseudonymizationHash("b", 1L))$status, "not_found")
  result <- search(pseudonymizationHash("a", 1L))
  expect_equal(result$status, "unique")
  expect_equal(result$matches$patient_id, "a")
  expect_equal(result$patient_status, "unique")
  expect_equal(search("absent")$status, "not_found")
  for (action in c("redact", 'generalize(format = "YYYY-MM")', 'pseudonym(sheet = "users")')) {
    changed <- data.table::copy(rules)
    changed$PSEUDONYMIZATION_RULE <- action
    expect_equal(search("x", changed)$status, "unsupported_rule")
  }
  changed <- data.table::copy(rules)
  changed$PSEUDONYMIZATION_RULE <- "keep"
  expect_equal(search("a", changed)$status, "unchanged")
  # Deliberately short hashes make an actual collision test practical.
  candidates <- paste0("id", 1:100)
  hashes <- pseudonymizationHash(candidates, 1L)
  collision <- hashes[which(duplicated(hashes))[1L]]
  originals <- candidates[hashes == collision][1:2]
  DBI::dbAppendTable(
    connection, DBI::Id(schema = "depseud_test", table = "v_patient"),
    data.frame(pat_id = originals)
  )
  writePseudo("patient", data.frame(patient_id = 4:5, pat_id = rep(collision, 2L)))
  expect_equal(search(collision)$status, "multiple")
  expect_equal(DBI::dbGetQuery(connection, "SELECT count(*) n FROM depseud_test.v_patient")$n, 5)
  DBI::dbExecute(connection, "CREATE TABLE depseud_test.v_encounter (enc_id text, enc_patient_ref text, encounter_id serial primary key)")
  DBI::dbExecute(connection, "INSERT INTO depseud_test.v_encounter VALUES ('case1','Patient/a'), ('case2','Patient/missing')")
  encounter_rules <- data.table::data.table(
    SOURCE = "fhir", SOURCE_TYPE = "table_description",
    TABLE_OR_RESOURCE = "encounter", RESOURCE = "Encounter",
    COLUMN_NAME = c("enc_id", "enc_patient_ref"),
    FHIR_EXPRESSION = c("id", "subject/reference"), PSEUDONYMIZATION_RULE = "cryptoHash(8)"
  )
  enc <- data.frame(
    encounter_id = c(2L, 1L, 1L),
    enc_id = pseudonymizationHash(c("case2", "case1", "case1"), 8L),
    enc_patient_ref = pseudonymizationHashReference(c("Patient/missing", "Patient/a", "Patient/a"), 8L)
  )
  writePseudo("encounter", enc)
  requests <- data.frame(
    table = c("encounter", "patient", "encounter", "encounter", "encounter", "encounter"),
    column = c("enc_id", "pat_id", "enc_id", "enc_patient_ref", "enc_id", "enc_id"),
    pseudonym = c(
      pseudonymizationHash("case1", 8L), collision, "absent",
      pseudonymizationHashReference("Patient/a", 8L), pseudonymizationHash(c("case2", "case1"), 8L)
    )
  )
  batch <- depseudonymizeSnapshotValues(connection, requests,
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo",
    rules = data.table::rbindlist(list(rules, encounter_rules)), chunk_size = 1L
  )$results
  expect_equal(unique(batch$request), 1:6)
  expect_true(all(batch$status[batch$request == 2L] == "multiple"))
  expect_equal(batch$status[batch$request == 3L], "not_found")
  expect_equal(batch$original_value[batch$request == 4L], "Patient/a")
  expect_equal(batch$patient_status[batch$request == 5L], "missing_relationship")
  expect_equal(batch$original_value[batch$request %in% c(1L, 6L)], rep("case1", 2L))
  requests$pseudonym[2L] <- ""
  expect_error(depseudonymizeSnapshotValues(connection, requests), "Invalid request number 2")
  lookup <- function(value, column = "enc_id") depseudonymizeSnapshotValue(
    connection, value, "encounter", column,
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo", rules = encounter_rules
  )
  expect_equal(lookup(pseudonymizationHash("case1", 8L))$matches$patient_id, "a")
  expect_equal(lookup(pseudonymizationHash("case2", 8L))$patient_status, "missing_relationship")
  expect_equal(lookup(pseudonymizationHashReference("Patient/a", 8L), "enc_patient_ref")$status, "unique")
  # Even when both hashes were requested, swapped technical IDs must fail.
  swapped <- enc[1:2, ]
  swapped$encounter_id <- rev(swapped$encounter_id)
  writePseudo("encounter", swapped)
  expect_error(depseudonymizeSnapshotValues(connection, requests[c(1, 5), ],
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo",
    rules = encounter_rules
  ), "Lookup failed")
  swapped$encounter_id <- 90:91
  writePseudo("encounter", swapped)
  absent <- lookup(swapped$enc_id[1])
  expect_equal(absent$status, "missing_raw_row")
  expect_equal(nrow(absent$matches), 0L)
  expect_equal(absent$missing_ids$technical_id, "90")
  writePseudo("encounter", rbind(enc[2, ], swapped, swapped))
  mixed <- depseudonymizeSnapshotValues(connection, requests[c(1, 5, 6, 3), ],
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo",
    rules = encounter_rules, chunk_size = 1L
  )
  expect_equal(mixed$results$status, c("partial", "missing_raw_row", "partial", "not_found"))
  expect_equal(mixed$results$original_value, c("case1", NA, "case1", NA))
  expect_equal(mixed$missing_ids, data.table::data.table(
    request = 1:3, table = "encounter", column = "enc_id",
    technical_id_column = "encounter_id", technical_id = c("91", "90", "91")
  ))
  expect_equal(lookup(swapped$enc_id[2])$status, "partial")
  DBI::dbExecute(connection, "CREATE TABLE depseud_test.v_medication (med_id text, medication_id serial primary key)")
  writePseudo("medication", data.frame(medication_id = 1L, med_id = pseudonymizationHash("med1", 1L)))
  DBI::dbExecute(connection, "INSERT INTO depseud_test.v_medication VALUES ('med1')")
  medication_rules <- data.table::copy(rules)
  medication_rules$TABLE_OR_RESOURCE <- "medication"
  medication_rules$RESOURCE <- "Medication"
  medication_rules$COLUMN_NAME <- "med_id"
  medication <- depseudonymizeSnapshotValue(connection, pseudonymizationHash("med1", 1L),
    "medication", "med_id",
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo", rules = medication_rules
  )
  expect_equal(medication$status, "unique")
  expect_equal(medication$patient_status, "not_applicable")
  DBI::dbExecute(connection, paste0(
    "CREATE VIEW depseud_test.v_location AS ",
    "SELECT 1 AS location_id, current_setting('transaction_read_only')::text loc_id"
  ))
  medication_rules$TABLE_OR_RESOURCE <- "location"
  medication_rules$RESOURCE <- "Location"
  medication_rules$COLUMN_NAME <- "loc_id"
  DBI::dbExecute(pseudo, paste0(
    "CREATE VIEW depseud_pseudo.v_location AS SELECT 1 AS location_id, '",
    pseudonymizationHash("on", 1L), "' AS loc_id WHERE current_setting('transaction_read_only') = 'on'"
  ))
  readonly <- depseudonymizeSnapshotValue(connection, pseudonymizationHash("on", 1L),
    "location", "loc_id",
    source_schema = "depseud_test", pseudonym_connection = pseudo, pseudonym_schema = "depseud_pseudo", rules = medication_rules
  )
  expect_equal(readonly$matches$original_value, "on")
})

test_that("case export stays within current snapshot, patient and main encounter", {
  skip_if_not(nzchar(Sys.getenv("INTERPOLAR_DEPSEUD_TEST_PORT")))
  raw <- connectDepseudonymizationTest()
  pseudo <- connectDepseudonymizationTest()
  on.exit(DBI::dbDisconnect(raw))
  on.exit(DBI::dbDisconnect(pseudo), add = TRUE)
  DBI::dbExecute(raw, "CREATE SCHEMA case_raw")
  on.exit(DBI::dbExecute(raw, "DROP SCHEMA case_raw CASCADE"), add = TRUE, after = FALSE)
  DBI::dbExecute(pseudo, "CREATE SCHEMA case_pseudo")
  on.exit(DBI::dbExecute(pseudo, "DROP SCHEMA case_pseudo CASCADE"), add = TRUE, after = FALSE)
  createSnapshotVersionView(raw, "test", view_schema = "case_raw")
  createSnapshotVersionView(pseudo, "test", view_schema = "case_pseudo", database_content_type = "pseudonymized_snapshot")
  sources <- getDefaultSnapshotPseudonymizationRuleSources(testthat::test_path("../../../.."))
  rules <- loadPseudonymizationRules(sources$table_descriptions, sources$snapshot_extensions)
  tables <- broadConsentSnapshotFixtureTables()
  tables$encounter$enc_patient_ref[3] <- "Patient/p1"
  tables$encounter$enc_location_ref <- c(NA, "Location/loc", NA)
  tables$medicationrequest$medreq_encounter_calculated_ref <- "Encounter/main"
  tables$observation$obs_encounter_calculated_ref[3] <- "Encounter/other"
  tables$observation$obs_value <- 11:16
  hash <- function(x) pseudonymizationHash(x, DEFAULT_CRYPTO_HASH_MAX_LENGTH)
  for (base in c("patient", "encounter", "medicationrequest", "observation", "medication", "location")) {
    rows <- tables[[base]]
    view <- paste0("v_", base, "_last_version")
    write <- function(con, schema, name) DBI::dbWriteTable(con, DBI::Id(schema = schema, table = name), rows)
    if (base == "observation") rows <- rows[-5, ]
    write(raw, "case_raw", view)
    if (base %in% c("patient", "encounter")) write(raw, "case_raw", paste0("v_", base))
    if (base == "observation") {
      rows <- rows[-2, ]
      rows$observation_id[1] <- 99L
    }
    meta <- getPseudonymizationRulesForTable(rules, base, "fhir")
    id <- getBroadConsentResourceSpec(meta, names(rows))$id
    rows[[id]] <- hash(rows[[id]])
    for (field in grep("_ref$", names(rows), value = TRUE)) {
      rows[[field]] <- pseudonymizationHashReference(rows[[field]], DEFAULT_CRYPTO_HASH_MAX_LENGTH)
    }
    write(pseudo, "case_pseudo", view)
    if (base == "encounter") write(pseudo, "case_pseudo", "v_encounter")
  }
  requests <- data.frame(
    table = "encounter", column = "enc_id",
    pseudonym = hash(c("ward", "ward", "absent", "other")), scope = c("case", "value", "case", "case")
  )
  run <- function() depseudonymizeSnapshotValues(raw, requests,
    source_schema = "case_raw",
    pseudonym_connection = pseudo, pseudonym_schema = "case_pseudo", rules = rules, chunk_size = 1L
  )
  result <- run()
  expect_equal(result$results$case_status, c("partial", "not_requested", "unresolved", "selected"))
  expect_equal(names(result$cases), c("1", "4"))
  first <- result$cases[["1"]]
  expect_setequal(first$encounter$enc_id, c("main", "ward"))
  expect_equal(first$patient$pat_id, "p1")
  expect_equal(first$observation$obs_value, 16L)
  expect_equal(first$medicationrequest$medreq_id, "req1")
  expect_setequal(first$medication$med_id, c("m1", "ingredient"))
  expect_equal(first$location$loc_id, "loc")
  expect_equal(result$cases[["4"]]$observation$obs_value, 13L)
  expect_equal(result$missing_ids$technical_id, "99")
  DBI::dbExecute(raw, "UPDATE case_raw.v_observation_last_version SET obs_patient_ref = 'Patient/p2' WHERE observation_id = 6")
  expect_error(run(), "Case verification failed")
  requests$column[1] <- "enc_patient_ref"
  expect_error(run(), "Invalid request")
})

test_that("lookup preserves local snapshot IDs without accepting unrelated references", {
  expect_equal(
    normalizeSnapshotLookupReference(c("Patient/p_1", "p_1", "Encounter/p_1", "Patient/p_1/other", NA)),
    c("p_1", "p_1", NA, NA, NA)
  )
  expect_equal(normalizeSnapshotLookupReference("Encounter/e_1", "Encounter"), "e_1")
  expect_true(is.na(normalizeBroadConsentReference("Patient/p_1")))
})
