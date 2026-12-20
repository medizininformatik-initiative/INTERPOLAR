test_that("laboratory conversion and overlapping normality use documented observations", {
  x <- data.table::data.table(
    obs_patient_ref = "Patient/p", obs_status = "final", obs_code_code = "62238-1",
    start_datetime = as.POSIXct("2025-01-01", tz = "UTC"),
    obs_valuequantity_value = c(89, 130, 131, NA_real_),
    obs_valuequantity_code = "mL/min/{1.73_m2}", obs_valuequantity_unit = "mL/min/{1.73_m2}",
    obs_referencerange_low_value = c(90, 90, 90, NA_real_),
    obs_referencerange_high_value = c(130, 130, 130, NA_real_),
    obs_referencerange_low_code = "mL/min/{1.73_m2}",
    obs_referencerange_high_code = "mL/min/{1.73_m2}"
  )
  mapping <- data.table::data.table(
    LOINC = "62238-1", LOINC_PRIMARY = "62238-1",
    UNIT = "mL/min/{1.73_m2}", CONVERSION_FACTOR = 1, CONVERSION_UNIT = "mL/min"
  )
  result <- prepareCohortLaboratory(x, mapping)
  expect_equal(result$value_reference, c(89, 130, 131, NA_real_))
  expect_equal(result$normal, c(FALSE, TRUE, FALSE, NA))
  expect_equal(result$abnormal, c(TRUE, FALSE, TRUE, NA))
  expect_true(all(result$egfr))
  expect_true(all(result$compatible_unit))
  expect_equal(result$numeric_ok, c(TRUE, TRUE, TRUE, FALSE))
  expect_equal(nrow(prepareCohortLaboratory(x[0], mapping)), 0L)
  by_status <- data.table::copy(x)[, obs_status := c("preliminary", "amended", "unknown", NA_character_)]
  result <- prepareCohortLaboratory(by_status, mapping)
  expect_identical(result$obs_status, c("preliminary", "amended", "unknown", NA_character_))
  expect_equal(result$numeric_ok, c(TRUE, TRUE, TRUE, FALSE))
  mapping[, `:=`(
    LOINC = "1234-5", LOINC_PRIMARY = "1234-5", UNIT = "mg/dL",
    CONVERSION_FACTOR = 18.0182, CONVERSION_UNIT = "mmol/L"
  )]
  x[, `:=`(
    obs_code_code = "1234-5", obs_valuequantity_value = 5,
    obs_valuequantity_code = "mmol/L", obs_valuequantity_unit = "mmol/L"
  )]
  result <- prepareCohortLaboratory(x, mapping)
  expect_equal(result$value_reference, rep(90.091, 4), tolerance = 1e-5)
})

test_that("laboratory blocks use the same units and local limits on different sets of codes", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = c("mixed", "no_range", "bad_unit", "bad_code"), age = 50,
    hospital_start = time, code_cutoff = time + 50, hospital_end = time + 100
  )
  x <- data.table::data.table(
    obs_patient_ref = paste0("Patient/", cases$patient_id[c(1, 1, 1, 2, 3, 4)]),
    obs_code_code = c("1234-5", "12345-6", "12345-6", "12345-6", "12345-6", "invalid"),
    start_datetime = time + c(0, 50, 100, 0, 0, 0),
    obs_valuequantity_value = c(8, 8, 12, 12, 12, 12),
    obs_valuequantity_code = c("mg/dL", NA, "mg/dL", "mg/dL", "invalid", "mg/dL"),
    obs_valuequantity_unit = c(rep("mg/dL", 4), "invalid", "mg/dL"),
    obs_referencerange_low_value = NA_real_, obs_referencerange_low_code = NA_character_,
    obs_referencerange_high_value = c(100, 100, 100, NA, 100, 100), obs_referencerange_high_code = "mg/L"
  )
  mapping <- data.table::data.table(
    LOINC = "1234-5", LOINC_PRIMARY = "1234-5", UNIT = "mg/dL", CONVERSION_FACTOR = 1, CONVERSION_UNIT = "mg/dL"
  )
  obs <- prepareCohortLaboratory(x, mapping)
  empty <- obs[0, .(patient_id, start_datetime, code, icd_terminal = logical(), proc_code_code = character(), ops_terminal = logical())]
  result <- calculateCohortCodeFeatures(cases, empty, empty, obs, empty)
  for (offset in c(0, 12)) {
    metric <- function(row) result[[paste0("m", row + offset)]]
    expect_identical(metric(162), c(TRUE, TRUE, TRUE, FALSE))
    expect_identical(metric(164), c(TRUE, TRUE, FALSE, NA))
    expect_identical(metric(166), c(TRUE, TRUE, FALSE, NA))
    expect_identical(metric(169), c(offset == 12, NA, NA, NA))
    expect_identical(metric(171), c(TRUE, NA, NA, NA))
    expect_identical(metric(210), c(TRUE, FALSE, FALSE, FALSE))
    expect_identical(metric(217), c(FALSE, NA, NA, NA))
    expect_equal(metric(186), c(2, 1, 1, 0))
    expect_equal(metric(193), c(as.integer(offset == 12), 0, 0, 0))
    expect_equal(metric(195), c(2, 0, 0, 0))
    expect_equal(metric(234), c(1, 0, 0, 0))
  }
})

test_that("eGFR presence includes negative cases only for evaluable windows", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  cases <- data.table::data.table(
    patient_id = c("absent", "unusable", "early", "late", "no_cutoff", "no_end", "reversed"),
    age = 50, hospital_start = time, hospital_end = time + c(rep(100, 5), NA, -1),
    code_cutoff = time + c(50, 50, 50, 50, NA, 50, -1)
  )
  obs <- data.table::data.table(
    patient_id = c("unusable", "early", "early", "late", "no_cutoff"),
    start_datetime = time + c(10, 20, 50, 80, 10), code = "62238-1", relevant = TRUE,
    unit_ok = TRUE, numeric_ok = c(FALSE, rep(TRUE, 4)), egfr = TRUE,
    abnormal = NA, normal = NA, value_reference = c(NA, 70, 80, 110, 110)
  )
  empty <- obs[0, .(patient_id, start_datetime, code, icd_terminal = logical(), proc_code_code = character(), ops_terminal = logical())]
  result <- calculateCohortCodeFeatures(cases, empty, empty, obs, empty)
  expect_identical(result$m257, c(FALSE, FALSE, TRUE, FALSE, NA, FALSE, NA))
  expect_identical(result$m271, result$m257)
  expect_identical(result$m264, c(FALSE, FALSE, TRUE, TRUE, TRUE, NA, NA))
  expect_identical(result$m280, result$m264)
  # Reference ranges and fixed thresholds still require assessable measurements.
  expect_true(all(is.na(result$m260)))
  expect_identical(result$m274, c(NA, NA, TRUE, NA, NA, NA, NA))
  expect_identical(result$m285, c(NA, NA, FALSE, TRUE, TRUE, NA, NA))

  specification <- readCohortTemplate()$specification[
    metric_row %in% c(257, 264, 271, 280) & age_group == 0 & gender_group == 0
  ]
  cells <- calculateCohortCells(result, specification)
  expect_equal(cells[startsWith(address, "B"), value], rep(2, 4))
  expect_equal(cells[startsWith(address, "C"), value], rep(5, 4))
  expect_equal(cells[startsWith(address, "D"), value], c(1, 3, 1, 3))
  expect_equal(cells[startsWith(address, "E"), value], c(0.2, 0.6, 0.2, 0.6))
})

test_that("local laboratory counts and fixed eGFR thresholds use the appropriate units", {
  time <- as.POSIXct("2025-01-01", tz = "UTC")
  ids <- letters[1:8]
  reference_unit <- "mL/min/{1.73_m2}"
  units <- c("mg", "mg", "mg", rep(reference_unit, 4), NA_character_)
  x <- data.table::data.table(
    obs_patient_ref = paste0("Patient/", ids), obs_status = "final", obs_code_code = "62238-1",
    start_datetime = time, obs_valuequantity_value = c(95, 140, NA, 89, 90, 130, 131, 95),
    obs_valuequantity_code = units, obs_valuequantity_unit = units,
    obs_referencerange_low_value = 90, obs_referencerange_high_value = 130,
    obs_referencerange_low_code = units, obs_referencerange_high_code = units
  )
  mapping <- data.table::data.table(
    LOINC = "62238-1", LOINC_PRIMARY = "62238-1",
    UNIT = reference_unit, CONVERSION_FACTOR = 1, CONVERSION_UNIT = reference_unit
  )
  obs <- prepareCohortLaboratory(x, mapping)
  cases <- data.table::data.table(patient_id = ids, hospital_start = time, hospital_end = time, code_cutoff = time, age = 50)
  empty <- obs[0, .(patient_id, start_datetime, code, icd_terminal = logical(), proc_code_code = character(), ops_terminal = logical())]
  result <- calculateCohortCodeFeatures(cases, empty, empty, obs, empty)
  check <- function(fields, expected) {
    for (field in fields) expect_equal(result[[field]], expected, label = field)
  }
  check(c("m164", "m176"), c(rep(TRUE, 7), FALSE))
  check(c("m166", "m178", "m257", "m264", "m271", "m280"), c(TRUE, TRUE, FALSE, rep(TRUE, 4), FALSE))
  check(c("m260", "m267"), c(FALSE, TRUE, NA, TRUE, FALSE, FALSE, TRUE, NA))
  check(c("m262", "m269"), c(TRUE, FALSE, NA, FALSE, TRUE, TRUE, FALSE, NA))
  check(c("m274", "m283"), c(NA, NA, NA, TRUE, FALSE, FALSE, FALSE, NA))
  check(c("m276", "m285"), c(NA, NA, NA, FALSE, TRUE, TRUE, FALSE, NA))
  check(c("m278", "m287"), c(NA, NA, NA, FALSE, FALSE, FALSE, TRUE, NA))
})
