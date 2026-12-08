test_that("coverage partitions eligible IDs before system filtering in both scopes", {
  fixture <- codeSummaryAgeFixture()
  fixture$config$code_summary_exports$variants <- NULL
  setup <- c(
    "INSERT INTO encounter (enc_id,enc_age_at_admission) VALUES ('outside','40');",
    "DELETE FROM observation;",
    paste0(
      "INSERT INTO observation (obs_id,obs_encounter_calculated_ref,obs_code_system,obs_code_code,obs_code_version) VALUES ",
      "('mixed','Encounter/e2','http://loinc.org','a','1'),('mixed','Encounter/e2','http://loinc.org','a','2'),",
      "('mixed','Encounter/e2','http://snomed.info/sct','b',NULL),('mixed','Encounter/outside','urn:other','a',NULL),",
      "('other','Encounter/e2','urn:other','a',NULL),('partial','Encounter/e2',NULL,'a',NULL),",
      "('partial','Encounter/e2','http://loinc.org',NULL,NULL),('empty','Encounter/e2',NULL,NULL,NULL);"
    ),
    "UPDATE medicationrequest SET medreq_direct_system='http://fhir.de/CodeSystem/ifa/pzn',medreq_direct_code='123' WHERE medreq_id='ip-request';"
  )
  sheet <- createCoverageSheet(fixture$metadata, fixture$config,
    query_fun = function(query, ...) runCodeSummaryFixtureQuery(fixture, query, setup),
    table_description = fixture$description
  )
  obs <- sheet[resource == "Observation"]
  expect_equal(obs[combination == "Total", all], 4)
  expect_equal(obs[combination == "LOINC + Other system + SNOMED", all], 1)
  expect_equal(obs[combination == "LOINC + SNOMED", interpolar], 1)
  expect_equal(obs[combination == "LOINC + SNOMED", all], 0)
  expect_equal(obs[combination %in% c("Other system", "Incomplete coding only", "No coding"), all], rep(1, 3))
  req <- sheet[resource == "MedicationRequest"]
  expect_equal(req[combination == "ATC + PZN", interpolar], 1)
  expect_equal(req[combination == "Unresolved reference", interpolar], 1)
  expect_equal(sheet[resource == "Medication" & combination == "ATC", interpolar], 1)
  expect_equal(sheet[resource == "Condition" & combination == "Total", all], 0)

  old_dirs <- get0("MODULE_DIRS", envir = .GlobalEnv)
  assign("MODULE_DIRS", list(global_dir = tempdir()), envir = .GlobalEnv)
  on.exit(if (is.null(old_dirs)) rm("MODULE_DIRS", envir = .GlobalEnv) else assign("MODULE_DIRS", old_dirs, envir = .GlobalEnv))
  book <- writeExcelFile(list("Code System Coverage" = sheet), "coverage-test",
    count_columns = c("all", "interpolar")
  )
  exported <- openxlsx::read.xlsx(book)
  expect_equal(exported$all[exported$resource == "Observation" & exported$combination == "Total"], "<5")
  expect_equal(exported$all[exported$resource == "Condition" & exported$combination == "Total"], "0")
})

test_that("coverage leaves counts unavailable when the adult case selection is unavailable", {
  fixture <- codeSummaryFixture()
  fixture$config$code_summary_exports$variants <- NULL
  sheet <- createCoverageSheet(fixture$metadata, fixture$config,
    query_fun = function(...) stop("Unexpected coverage query"),
    table_description = fixture$description
  )
  expect_equal(nrow(sheet), 7L)
  expect_true(all(is.na(sheet$all) & is.na(sheet$interpolar)))
})

test_that("coverage rejects a partition that disagrees with the independent population", {
  fixture <- codeSummaryAgeFixture()
  fixture$config$code_summary_exports$variants <- NULL
  expect_error(createCoverageSheet(fixture$metadata, fixture$config,
    query_fun = function(...) data.table::data.table(scope = "all", combination = c("Total", "No coding"), n = c(2, 1)),
    table_description = fixture$description
  ), "Coverage total mismatch")
})
