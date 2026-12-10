etlutils::runLevel2("Calculate MRPs", {
  command_arguments <- NULL

  # # use this for debugging
  # if (interactive()) {
  #   command_arguments <- "mrp-check start-date=2025-12-01 end-date=2025-12-03"
  # }

  # load the command line arguments and rename them
  command_arguments <- etlutils::initCommandLineArguments(command_arguments = command_arguments)

  # Use calendar dates, matching the study-period defaults of Statistical Reports.
  phase_keys <- c(start_date = "phase_a_start", end_date = "phase_b_end")
  for (argument in names(phase_keys)) {
    if (!is.null(command_arguments[[argument]])) next
    phase_dates <- as.Date(etlutils::extractVariablesListValues("PHASES_WARD", phase_keys[[argument]]))
    phase_dates <- phase_dates[!is.na(phase_dates)]
    if (!length(phase_dates)) {
      stop(
        "No valid ", phase_keys[[argument]], " in PHASES_WARD; supply ",
        gsub("_", "-", argument), " explicitly."
      )
    }
    command_arguments[[argument]] <- if (argument == "start_date") min(phase_dates) else max(phase_dates)
  }
  for (argument in names(phase_keys)) {
    value <- command_arguments[[argument]]
    # Date-to-POSIXct conversion otherwise starts at UTC rather than local midnight.
    if (inherits(value, "Date")) value <- format(value, "%Y-%m-%d")
    command_arguments[[argument]] <- etlutils::as.POSIXctWithTimezone(value)
  }

  if (command_arguments$start_date > command_arguments$end_date) {
    stop("Parameter end_date (", command_arguments$end_date, ") must be greater than start_date (", command_arguments$start_date, ").")
  }

  mrpCheck(command_arguments$start_date, command_arguments$end_date)
})
