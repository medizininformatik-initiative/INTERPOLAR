#' Load patient procedures once and resolve their original OPS catalogue
#'
#' @param patient_ids Patients selected for cohort preparation.
#' @param encounters Already loaded latest Encounter records. Related origin
#'   encounters are fetched only if absent, including concurrent outpatient cases.
#' @param catalogue Annual terminal OPS catalogues from etlutils.
#' @param timezone Analysis time zone.
#' @return A list with prepared procedures and the reusable enriched Encounter set.
loadCohortProcedureData <- function(patient_ids, encounters, catalogue, timezone) {
  columns <- c(
    "proc_id", "proc_patient_ref", "proc_encounter_calculated_ref",
    "proc_code_system", "proc_code_version", "proc_code_code", "proc_status",
    "proc_performeddatetime", "proc_performedperiod_start"
  )
  patient_refs <- etlutils::fhirdataGetPatientReference(patient_ids)
  filter <- paste0(
    "WHERE proc_patient_ref IN ", etlutils::fhirdbGetQueryList(patient_refs),
    " AND proc_code_system IN ('http://fhir.de/CodeSystem/bfarm/ops',",
    " 'http://fhir.de/CodeSystem/dimdi/ops', 'https://terminologien.bfarm.de/fhir/CodeSystem/ops')"
  )
  procedures <- data.table::as.data.table(etlutils::dbGetReadOnlyQuery(
    dataprocessor::getQueryToLoadResourcesLastVersionFromDB("Procedure", columns, filter),
    lock_id = "Cohort Description: patient OPS"
  ))
  procedures <- retainCohortProcedureEvents(procedures)
  procedures[, start_datetime := pmin(proc_performeddatetime, proc_performedperiod_start, na.rm = TRUE)]
  encounters <- loadCohortOriginEncounters(procedures$proc_encounter_calculated_ref, encounters)
  list(
    procedures = prepareCohortOPS(procedures, encounters, catalogue, timezone),
    encounters = encounters
  )
}

# Reuse already loaded origins across diagnoses and procedures, including parallel cases.
loadCohortOriginEncounters <- function(references, encounters) {
  origins <- etlutils::fhirdataExtractIDs(references)
  missing_origins <- setdiff(origins[!is.na(origins) & nzchar(origins)], encounters$enc_id)
  if (length(missing_origins)) {
    more <- etlutils::fhirdataGetAllEncounters(
      missing_origins,
      lock_id_extension = "Cohort Description: coding origin encounters",
      column_names = c(
        "enc_id", "enc_patient_ref", "enc_main_encounter_calculated_ref",
        "enc_class_code", "enc_period_start", "enc_period_end", "enc_status"
      )
    )
    if (nrow(more)) {
      more <- more[!enc_status %in% cohortExcludedEncounterStatuses()]
      encounters <- unique(data.table::rbindlist(list(encounters, more), use.names = TRUE, fill = TRUE))
    }
  }
  encounters
}

# Exclude procedures explicitly not performed or recorded in error.
retainCohortProcedureEvents <- function(procedures) {
  procedures[!proc_status %in% c("preparation", "not-done", "cancelled", "entered-in-error")]
}

# Compare the same case-level first completed MedA used by the MedA location rows.
calculateCohortOperationTiming <- function(cases, procedures) {
  operations <- procedures[
    grepl("^5-[0-9][0-9a-z]", proc_code_code) & !grepl("^5-9[3-9]", proc_code_code),
    .(
      patient_id,
      case_id = etlutils::fhirdataExtractIDs(proc_encounter_calculated_ref, unique = FALSE),
      operation_time = as.numeric(start_datetime)
    )
  ]
  operations <- operations[!is.na(case_id) & nzchar(case_id)]
  # An undated operation may have preceded any dated operation in the same case.
  data.table::setorderv(operations, "operation_time", na.last = FALSE)
  first_operations <- operations[!duplicated(operations, by = c("patient_id", "case_id"))]
  cases[, m359 := NA]
  cases[first_operations, on = .(patient_id, case_id), m359 := first_meda_time <= i.operation_time]
  cases[, first_meda_time := NULL]
  cases
}
