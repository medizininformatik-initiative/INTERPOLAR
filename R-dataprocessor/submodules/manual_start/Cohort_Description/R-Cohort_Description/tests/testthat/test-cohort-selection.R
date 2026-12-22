test_that("first contact uses clinical start then original registration, never FHIR ID", {
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  contacts <- data.table::data.table(
    patient_id = "p", encounter_id = c("a", "z", "b"),
    ward_name = c("later-registration", "first", "later-contact"), encounter_found = TRUE,
    enc_main_encounter_calculated_ref = "Encounter/case", enc_period_start = time + c(0, 0, 60),
    enc_period_end = time + 86400, input_datetime = time + c(20, 10, 0), pids_per_ward_id = 1:3
  )
  expect_equal(selectFirstCohortContacts(contacts, "UTC")$ward_name, "first")
  expect_equal(selectFirstCohortContacts(contacts[3:1, ], "UTC")$ward_name, "first")
  contacts$input_datetime <- time
  contacts$pids_per_ward_id <- c(20L, 10L, 1L)
  expect_equal(selectFirstCohortContacts(contacts, "UTC")$ward_name, "first")
  contacts$enc_period_start[1] <- NA
  expect_error(selectFirstCohortContacts(contacts, "UTC"), "lack data")
})

test_that("MedA selections distinguish the whole case from its first IP interval", {
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = "p", case_id = "c",
    hospital_start = time, hospital_end = time + 10 * 86400,
    ip_start = time + 86400, ip_end = time + 3 * 86400
  )
  analyses <- data.table::data.table(
    patient_id = "p", meda_id = letters[1:5],
    meda_dat = time + c(0, 0.5, 1, 3, 5) * 86400,
    medikationsanalyse_complete = c("Incomplete", rep("Complete", 4))
  )
  result <- prepareCohortMedicationAnalyses(cases, analyses)
  expect_equal(result$first_case$meda_id, "b")
  expect_equal(result$first_ip$meda_id, "c")
  expect_equal(nrow(result$all_completed), 4L)
  expect_false(result$all_completed$on_first_ip[result$all_completed$meda_id == "d"])
  analyses$meda_dat[4] <- analyses$meda_dat[3]
  result <- prepareCohortMedicationAnalyses(cases, analyses)
  expect_equal(result$first_case$meda_id, "b")
  expect_setequal(result$first_ip$meda_id, c("c", "d"))
})

test_that("FAS duration and phase boundaries use exact timestamps", {
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  wards <- data.table::data.table(
    ward_name = "A", phase_a_start = time,
    phase_b_start = time + 60 * 86400, phase_b_end = time + 90 * 86400
  )
  periods <- buildCohortPeriods(wards)
  cases <- data.table::data.table(
    patient_id = letters[1:4], case_id = letters[1:4],
    ward_name = "A", age = c(18, 18, 18, 17), hospital_start = time,
    hospital_end = time + 10 * 86400, ip_start = time,
    ip_end = time + c(168 * 3600, 168 * 3600 - 1, 86400, 86400),
    has_completed_ip_meda = c(FALSE, FALSE, TRUE, TRUE),
    has_reviewed_algorithmic_mrp = FALSE, has_irrelevant_algorithmic_mrp = FALSE, has_relevant_algorithmic_mrp = FALSE,
    has_qualifying_manual_mrp = c(FALSE, FALSE, TRUE, TRUE)
  )
  result <- assignCohortPopulations(cases, periods, "UTC")
  expect_equal(result$case_id, letters[1:3])
  expect_equal(result$fas21, c(TRUE, FALSE, TRUE))
  expect_equal(result$fas22, c(FALSE, FALSE, TRUE))
  expect_equal(result$fas3, c(FALSE, FALSE, TRUE))
  cases$hospital_start <- time + 32 * 86400
  cases$ip_start <- time + 60 * 86400
  cases$ip_end <- time + 70 * 86400
  cases$hospital_end <- time + 118 * 86400
  expect_equal(nrow(assignCohortPopulations(cases, periods, "UTC")), 0L)
  cases$hospital_end <- cases$hospital_end - 1
  result <- assignCohortPopulations(cases, periods, "UTC")
  expect_setequal(result$phase, "CRS B")
})

test_that("BS can use a first-IP MedA without a documented hospital discharge", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = "p", case_id = "c", hospital_start = time,
    hospital_end = as.POSIXct(NA), ip_start = time, ip_end = time + 86400
  )
  analyses <- data.table::data.table(
    patient_id = "p", case_id = "c", meda_id = "m",
    meda_dat = time + 3600, medikationsanalyse_complete = "Complete", redcap_repeat_instance = 1L
  )
  expect_equal(prepareCohortMedicationAnalyses(cases, analyses)$first_ip$meda_id, "m")
})

test_that("CRS starts site-wide and ends per ward, with a shared discharge deadline", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  wards <- data.table::data.table(
    ward_name = c("A", "B"), phase_a_start = time,
    phase_b_start = time + c(60, 70) * 86400, phase_b_end = time + c(90, 100) * 86400
  )
  periods <- buildCohortPeriods(wards, timezone = "UTC")
  expect_true(all(periods[phase %in% c("CRS A", "CRS B")]$admission_start == time + 32 * 86400))
  expect_equal(periods[phase == "CRS B"]$admission_end, wards$phase_b_end)
  expect_equal(periods[phase == "CRS B"]$period_end, wards$phase_b_end)
  expect_equal(periods[phase == "CRS B"]$discharge_limit, time + c(128, 128) * 86400)
  cases <- data.table::data.table(
    patient_id = c("p", "q"), case_id = c("c", "d"),
    ward_name = c("A", "B"), age = 18, hospital_start = time + 50 * 86400,
    hospital_end = time + 99 * 86400, ip_start = time + 65 * 86400,
    ip_end = time + 72 * 86400, has_completed_ip_meda = TRUE, has_reviewed_algorithmic_mrp = FALSE, has_irrelevant_algorithmic_mrp = FALSE, has_relevant_algorithmic_mrp = FALSE,
    has_qualifying_manual_mrp = FALSE
  )
  result <- assignCohortPopulations(cases, periods, "UTC")
  expect_setequal(result[ward_name == "A"]$phase, "CRS B")
  expect_setequal(result[ward_name == "B"]$phase, "CRS A")
  cases[, ip_start := time + 90 * 86400]
  cases[, ip_end := ip_start + 86400]
  for (source in c("regular", "broad_consent")) {
    result <- assignCohortPopulations(cases, buildCohortPeriods(wards, source, "UTC"), "UTC")
    expect_equal(result[phase %in% c("CRS B", "RES")]$ward_name, "B")
  }
})


test_that("invalid first contacts report aggregate causes without exposing identifiers", {
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  contacts <- data.table::data.table(
    patient_id = "private-patient", encounter_id = paste0("private-contact-", 1:5),
    ward_name = "private-ward", encounter_found = c(FALSE, TRUE, TRUE, TRUE, TRUE),
    enc_main_encounter_calculated_ref = c(NA, "", rep("Encounter/private-case", 3)),
    enc_period_start = c(as.POSIXct(NA), rep(time, 4)),
    enc_period_end = time + 86400, input_datetime = c(rep(time, 2), as.POSIXct(NA), time, time),
    pids_per_ward_id = c(1L, 2L, 3L, NA_integer_, 5L)
  )
  # A second coding repeats the first invalid contact; the fifth contact is valid.
  contacts <- data.table::rbindlist(list(contacts, contacts[1]))
  before <- data.table::copy(contacts)
  error <- tryCatch(selectFirstCohortContacts(contacts, "UTC"), error = identity)
  expect_s3_class(error, "error")
  message <- conditionMessage(error)
  expect_match(message, "5 known IP assignment row(s)", fixed = TRUE)
  expect_match(message, "Affected distinct contacts (patient/Encounter): 4; rows without complete contact key: 0", fixed = TRUE)
  expect_match(message, "Affected identifiable cases (patient/case): 1; rows without complete case key: 3", fixed = TRUE)
  expect_match(message, "encounter_not_found=2, missing_case_id=3, missing_contact_start=2, missing_input_datetime=1, missing_pids_per_ward_id=1", fixed = TRUE)
  expect_false(grepl("private-", message, fixed = TRUE))
  expect_equal(contacts, before)
  contacts[1, patient_id := NA_character_]
  message <- conditionMessage(tryCatch(selectFirstCohortContacts(contacts, "UTC"), error = identity))
  expect_match(message, "rows without complete contact key: 1", fixed = TRUE)
})


test_that("unlinked contacts are excluded with identifiers only in a local diagnostic file", {
  directory <- tempfile("cohort-diagnostics-")
  on.exit(unlink(directory, recursive = TRUE), add = TRUE)
  time <- as.POSIXct("2026-01-01", tz = "UTC")
  contacts <- data.table::data.table(
    patient_id = "private-patient", encounter_id = c("private-missing", "private-present"),
    ward_name = "ward", encounter_found = c(FALSE, TRUE),
    enc_main_encounter_calculated_ref = c(NA, "Encounter/case"),
    enc_period_start = c(as.POSIXct(NA), time), enc_period_end = time + 86400,
    input_datetime = time, pids_per_ward_id = 1:2
  )
  before <- data.table::copy(contacts)
  messages <- character()
  output <- capture.output(result <- withCallingHandlers(
    retainLinkedCohortContacts(contacts, directory),
    message = function(m) {
      messages <<- c(messages, conditionMessage(m))
      invokeRestart("muffleMessage")
    }
  ))
  expect_equal(result, contacts[2])
  expect_equal(contacts, before)
  expect_false(any(grepl("private-", c(messages, output), fixed = TRUE)))
  expect_match(messages[1], "excluded 1")
  path <- file.path(directory, "unlinked_station_contacts.csv")
  expect_equal(data.table::fread(path)$encounter_id, "private-missing")
  expect_equal(selectFirstCohortContacts(result, "UTC")$encounter_id, "private-present")
  # Linked contacts with missing chronology still fail the existing validation.
  result[, enc_period_start := as.POSIXct(NA)]
  expect_error(selectFirstCohortContacts(result, "UTC"), "lack data")
  expect_message(retainLinkedCohortContacts(contacts[2], directory), "excluded 0")
  expect_equal(nrow(data.table::fread(path)), 0L)
  expect_message(empty <- retainLinkedCohortContacts(contacts[1], directory), "excluded 1")
  expect_equal(nrow(empty), 0L)
})

test_that("BC drops unavailable cases without promoting a possible later IP contact", {
  start <- as.POSIXct("2025-01-01", tz = "UTC")
  contacts <- data.table::data.table(
    patient_id = c("p", "p", "p", "q", "q"),
    encounter_id = c("orphan", "later", "other", "linked", "missing"),
    enc_main_encounter_calculated_ref = c(NA, "Encounter/a", "Encounter/b", "Encounter/c", "Encounter/d"),
    enc_period_start = start + c(1, 2, 12, 4, 5) * 86400,
    enc_period_end = start + c(2, 3, 13, 5, 6) * 86400
  )
  encounters <- data.table::data.table(
    enc_patient_ref = c("Patient/p", "Patient/p", "Patient/q"), enc_id = c("a", "b", "c"),
    enc_period_start = start + c(0, 10, 3) * 86400
  )
  directory <- tempfile()
  on.exit(unlink(directory, recursive = TRUE))
  expect_message(
    retained <- retainCohortContactsWithHospitalCase(contacts, encounters, directory, "UTC"),
    "2 linked cases before eligibility"
  )
  expect_equal(retained$encounter_id, c("other", "linked"))
  excluded <- data.table::fread(file.path(directory, "unavailable_hospital_cases.csv"))
  expect_setequal(excluded$encounter_id, c("orphan", "later", "missing"))

  # An unassigned same-day contact between a linked short stay and the first
  # linked overnight stay cannot displace that overnight stay.
  contacts <- data.table::rbindlist(list(
    contacts,
    contacts[encounter_id == "later"][, `:=`(
      encounter_id = "short", enc_period_start = start, enc_period_end = start + 60
    )]
  ))
  contacts[encounter_id == "orphan", enc_period_end := enc_period_start + 60]
  expect_message(
    retained <- retainCohortContactsWithHospitalCase(contacts, encounters, directory, "UTC"),
    "0 cases with uncertain first overnight"
  )
  expect_setequal(retained$encounter_id, c("short", "later", "other", "linked"))
  contacts[encounter_id == "orphan", enc_period_end := as.POSIXct(NA)]
  expect_message(
    retained <- retainCohortContactsWithHospitalCase(contacts, encounters, directory, "UTC"),
    "1 cases with uncertain first overnight"
  )
  expect_setequal(retained$encounter_id, c("other", "linked"))
})

test_that("a short first contact does not displace the first overnight INTERPOLAR stay", {
  time <- as.POSIXct("2026-01-01 10:00:00", tz = "UTC")
  contacts <- data.table::data.table(
    patient_id = c("p", "p", "p", "q", "r", "r"),
    encounter_id = paste0("contact", 1:6),
    ward_name = c("short", "overnight", "later", "only-short", "unknown", "overnight"),
    encounter_found = TRUE,
    enc_main_encounter_calculated_ref = paste0("Encounter/", c("p", "p", "p", "q", "r", "r")),
    enc_period_start = time + c(0, 86400, 3 * 86400, 0, 0, 86400),
    enc_period_end = time + c(60, 2 * 86400, 4 * 86400, 60, NA, 2 * 86400),
    input_datetime = time, pids_per_ward_id = 1:6
  )
  result <- selectFirstCohortContacts(contacts, "UTC")
  expect_identical(result$encounter_id, c("contact2", "contact6"))
  expect_identical(result$m364, c(TRUE, NA))
})

test_that("a date includes the full local day but explicit times are exclusive", {
  zone <- "Europe/Berlin"
  values <- c("2026-03-29", "2026-10-25", "2026-08-31", "2026-08-31 00:00:00", "2026-08-31 12:45")
  expect_equal(
    format(cohortEndBoundary(values, zone), "%F %R", tz = zone),
    c("2026-03-30 00:00", "2026-10-26 00:00", "2026-09-01 00:00", "2026-08-31 00:00", "2026-08-31 12:45")
  )
})

test_that("additional wards map to a single configured analysis ward", {
  defs <- list(COMBINE_WARDS_FOR_ANALYSIS_1 = c("regular_ward = 'A'", "additional_wards = 'B', 'C'"))
  expect_identical(cohortWardAliases("A", defs), c(B = "A", C = "A"))
  expect_length(cohortWardAliases("A", list()), 0)
  expect_error(cohortWardAliases("Z", defs), "Invalid")
  defs$COMBINE_WARDS_FOR_ANALYSIS_2 <- defs[[1]]
  expect_error(cohortWardAliases("A", defs), "duplicate")
})
