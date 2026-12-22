classifyCohortHospitalDeaths <- function(admission, discharge, death, timezone) {
  result <- rep(FALSE, length(discharge))
  # Snapshot months are stored as YYYY-MM text. A partly overlapping month
  # could place the death on either side of admission or discharge.
  month <- grepl("^\\d{4}-\\d{2}$", as.character(death))
  exact <- which(!is.na(death) & !month)
  death_time <- death[exact]
  if (is.character(death_time)) {
    death_time <- lubridate::ymd_hms(death_time, truncated = 3, tz = timezone, quiet = TRUE)
  }
  inside <- death_time >= admission[exact] & death_time <= discharge[exact]
  result[exact[which(inside)]] <- TRUE

  if (any(month)) {
    first <- as.POSIXct(paste0(death[month], "-01"), tz = timezone, format = "%Y-%m-%d")
    next_month <- lubridate::ceiling_date(first, "month", change_on_boundary = TRUE)
    contained <- admission[month] <= first & discharge[month] >= next_month
    result[which(month)[which(contained)]] <- TRUE
  }
  result
}

#' Build one case record from the first known IP stay and hospital Encounter
#' @param first First-contact selections.
#' @param contacts All linked known IP assignments.
#' @param encounters Latest related Encounter rows.
#' @param patients Latest Patient demographics.
#' @param timezone Analysis time zone.
#' @return Unique case rows with demographics and basic stay metrics.
buildCohortCases <- function(first, contacts, encounters, patients, timezone) {
  e <- data.table::copy(data.table::as.data.table(encounters))
  has_snapshot_age <- "enc_age_at_admission" %in% names(e)
  e[, patient_id := etlutils::fhirdataExtractIDs(enc_patient_ref, unique = FALSE)]
  if (!"enc_age_at_admission" %in% names(e)) e[, enc_age_at_admission := NA_real_]
  hospital <- unique(e[, .(
    patient_id,
    case_id = enc_id,
    hospital_start = enc_period_start, hospital_end = enc_period_end,
    age = enc_age_at_admission
  )])
  hospital <- hospital[case_id %in% first$case_id]
  if (anyDuplicated(hospital, by = c("patient_id", "case_id")))
    stop("Conflicting hospital intervals or admission ages.")
  death_dispositions <- unique(e[enc_id %in% hospital$case_id & (
    (enc_hospitalization_dischargedisposition_system %in%
      "http://fhir.de/CodeSystem/dkgev/EntlassungsgrundErsteUndZweiteStelle" &
      enc_hospitalization_dischargedisposition_code %in% "07") |
      (enc_hospitalization_dischargedisposition_system %in%
        "http://terminology.hl7.org/CodeSystem/discharge-disposition" &
        enc_hospitalization_dischargedisposition_code %in% "exp")
  ), .(patient_id, case_id = enc_id)])
  cases <- merge(
    first[, .(patient_id, case_id, ward_name, encounter_id,
      ip_start = enc_period_start, ip_end = enc_period_end, m364
    )], hospital,
    by = c("patient_id", "case_id"), all.x = TRUE, sort = FALSE
  )
  patients <- unique(data.table::as.data.table(patients)[
    ,
    .(patient_id = pat_id, birthdate = pat_birthdate, gender = pat_gender, pat_deceaseddatetime)
  ])
  if (anyDuplicated(patients$patient_id)) stop("Conflicting patient demographics.")
  cases <- merge(cases, patients, by = "patient_id", all.x = TRUE, sort = FALSE)
  cases[, m373 := classifyCohortHospitalDeaths(
    hospital_start, hospital_end, pat_deceaseddatetime, timezone
  )]
  cases[death_dispositions, on = .(patient_id, case_id), m373 := TRUE]
  cases[, pat_deceaseddatetime := NULL]
  if (!has_snapshot_age) cases[, age := etlutils::completedYears(
    as.Date(birthdate, tz = timezone), as.Date(hospital_start, tz = timezone)
  )]
  cases[age < 0, age := NA_real_]
  cases[!gender %in% c("male", "female", "other", "unknown"), gender := NA_character_]
  cases[, gender := data.table::fifelse(gender %in% c("other", "unknown"), "other", gender)]
  counts <- contacts[, .(
    m17 = data.table::uniqueN(encounter_id),
    m18 = data.table::uniqueN(ward_name)
  ), by = .(patient_id, case_id)]
  cases <- merge(cases, counts, by = c("patient_id", "case_id"), all.x = TRUE, sort = FALSE)
  cases[, `:=`(
    m15 = as.numeric(difftime(ip_start, hospital_start, units = "days")),
    m43 = as.numeric(difftime(hospital_end, hospital_start, units = "days")),
    m62 = as.numeric(difftime(ip_end, ip_start, units = "days"))
  )]
  cases
}

#' Load and prepare source data once through established manual-submodule helpers
#' @param prepared Encounter preparation result.
#' @param timezone Analysis time zone.
#' @return Cases, normalised clinical events and aggregate quality diagnostics.
loadCohortAnalysisData <- function(prepared, timezone) {
  runCohortStep("Select first stays and prepare patient demographics", {
    contacts <- prepared$known_ip_contacts
    contacts[, case_id := etlutils::fhirdataExtractIDs(enc_main_encounter_calculated_ref, unique = FALSE)]
    first <- selectFirstCohortContacts(contacts, timezone)
    patients <- getResourcesFromDB(
      "Patient", c("pat_id", "pat_birthdate", "pat_gender", "pat_deceaseddatetime"),
      unique(first$patient_id)
    )
    if (identical(prepared$source, "broad_consent")) {
      missing_patient <- first[!patient_id %in% patients$pat_id]
      data.table::fwrite(
        missing_patient[, .(patient_id, case_id, encounter_id)],
        file.path(prepared$diagnostic_dir, "unavailable_patients.csv"),
        na = "NA"
      )
      message("Cohort Description: excluded ", nrow(missing_patient), " BC cases without a Patient resource.")
      first <- first[patient_id %in% patients$pat_id]
    }
    cases <- buildCohortCases(first, contacts, prepared$encounters, patients, timezone)
  })
  runCohortStep("Check overlapping hospital stays and count previous admissions", {
    # One read per source for both the overlap check and the IMP-only history metric.
    history <- getResourcesFromDB(
      "Encounter", c("enc_id", "enc_patient_ref", "enc_period_start", "enc_period_end", "enc_class_code"),
      unique(cases$patient_id),
      status_exclusion = cohortExcludedEncounterStatuses(),
      additional_conditions = c(
        "enc_type_system = 'http://fhir.de/CodeSystem/Kontaktebene'",
        "enc_type_code = 'einrichtungskontakt'", "enc_class_code IN ('IMP', 'SS')"
      )
    )
    history[, patient_id := etlutils::fhirdataExtractIDs(enc_patient_ref, unique = FALSE)]
    screening <- screenCohortOverlaps(
      cases, history, prepared$periods, timezone, prepared$diagnostic_dir
    )
    cases <- screening$cases
    history <- unique(history[enc_class_code == "IMP", .(patient_id, enc_id, start_datetime = enc_period_start)])
    windows <- cases[, .(patient_id, ip_start, case_id, case_row = .I)]
    previous <- history[windows,
      on = .(patient_id, start_datetime <= ip_start),
      nomatch = NULL, allow.cartesian = TRUE, .(case_row = i.case_row, current_case = i.case_id, enc_id)
    ]
    previous <- previous[enc_id != current_case, .(n = data.table::uniqueN(enc_id)), by = case_row]
    cases[, m360 := 0L]
    cases[previous$case_row, m360 := previous$n]
  })
  case_quality <- data.table::data.table(
    check = c(
      "known_ip_contacts", "cases_before_eligibility", "cases_missing_hospital_start",
      "cases_missing_hospital_end", "cases_missing_age"
    ),
    count = c(
      data.table::uniqueN(contacts, by = c("patient_id", "encounter_id")), nrow(cases),
      sum(is.na(cases$hospital_start)), sum(is.na(cases$hospital_end)), sum(is.na(cases$age))
    )
  )
  quality <- data.table::rbindlist(list(screening$quality, case_quality))
  if (!nrow(cases)) return(list(cases = cases, quality = quality))
  runCohortStep("Load and evaluate medication analyses and manual MRPs", {
    record_ids <- unique(dataprocessor::loadExistingRecordIDsFromDB(unique(cases$patient_id)))
    data.table::setnames(record_ids, "pat_id", "patient_id")
    if (anyDuplicated(record_ids$record_id)) stop("REDCap records map to multiple patients.")
    analyses <- etlutils::getMedikationsanalyseFeData(
      "Cohort Description: MedA",
      "v_medikationsanalyse_fe_last_version"
    )
    analyses <- merge(analyses, record_ids, by = "record_id", sort = FALSE)
    case_links <- etlutils::dbGetReadOnlyQuery(
      "SELECT DISTINCT record_id, fall_id AS fall_meda_id, fall_fhir_enc_id AS case_id FROM v_fall_fe_last_version",
      lock_id = "Cohort Description: MedA case links"
    )
    case_links <- case_links[record_id %in% record_ids$record_id]
    if (anyDuplicated(case_links, by = c("record_id", "fall_meda_id")))
      stop("Ambiguous MedA hospital-case links.")
    analyses <- merge(analyses, case_links, by = c("record_id", "fall_meda_id"), sort = FALSE)
    validations <- etlutils::dbGetReadOnlyQuery(
      paste0(
        "SELECT DISTINCT record_id, mrp_meda_id AS meda_id, mrp_id, ",
        "mrp_dokup_hand_emp_akz AS outcome FROM v_mrpdokumentation_validierung_fe_last_version"
      ),
      lock_id = "Cohort Description: manual MRP validation"
    )
    validations <- merge(validations, record_ids, by = "record_id", sort = FALSE)
    cases <- calculateCohortMedAFeatures(
      cases, analyses, contacts, validations,
      loadCohortAlgorithmicReviews(record_ids),
      diagnostic_dir = prepared$diagnostic_dir
    )
  })
  patient_ids <- unique(cases$patient_id)
  runCohortStep("Load diagnoses and validate ICD catalogue membership", {
    diagnoses <- getConditionsFromDB(patient_ids)
    encounters <- loadCohortOriginEncounters(diagnoses$con_encounter_calculated_ref, prepared$encounters)
    diagnoses <- prepareCohortCoding(
      diagnoses, encounters, etlutils::loadICDCatalogues(), timezone, "con", "icd"
    )
    diagnoses[, `:=`(
      patient_id = etlutils::fhirdataExtractIDs(con_patient_ref, unique = FALSE),
      code = con_code_code
    )]
  })
  runCohortStep("Load medication requests and resolve ATC codes", {
    requests <- getMedicationRequestsFromDB(patient_ids, status_exclusion = c("draft", "cancelled", "entered-in-error"))
    medications <- getATCMedicationsFromDB(requests, data.table::data.table(), data.table::data.table())
    medications <- appendATCColumns(requests, medications)
    medications[, `:=`(patient_id = etlutils::fhirdataExtractIDs(medreq_patient_ref, unique = FALSE), code = atc_code)]
  })
  observations <- runCohortStep("Load laboratory observations", getObservationsFromDB(patient_ids))
  observations <- runCohortStep(
    "Prepare laboratory values and reference ranges",
    prepareCohortLaboratory(observations, getLOINCMapping()$processed_content)
  )
  ops <- runCohortStep(
    "Load procedures and validate OPS catalogue membership",
    loadCohortProcedureData(patient_ids, encounters, etlutils::loadOPSCatalogues(), timezone)
  )
  cases <- runCohortStep("Compare first MedA with first operation start", {
    calculateCohortOperationTiming(cases, ops$procedures)
  })
  resource_quality <- data.table::data.table(
    check = c(
      "ops_catalogue_approximated", "ops_catalogue_unresolved", "icd_catalogue_approximated",
      "icd_catalogue_unresolved", "observations_missing_event_start", "diagnoses_missing_event_start"
    ),
    count = c(
      sum(ops$procedures$ops_year_approximated), sum(is.na(ops$procedures$ops_catalogue_year)),
      sum(diagnoses$icd_year_approximated), sum(is.na(diagnoses$icd_catalogue_year)),
      sum(is.na(observations$start_datetime)), sum(is.na(diagnoses$start_datetime))
    )
  )
  list(
    cases = runCohortStep(
      "Calculate clinical case features",
      calculateCohortCodeFeatures(cases, diagnoses, medications, observations, ops$procedures)
    ),
    quality = data.table::rbindlist(list(quality, resource_quality))
  )
}
