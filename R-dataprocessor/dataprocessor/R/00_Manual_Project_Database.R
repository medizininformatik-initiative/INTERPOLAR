DATAPROCESSOR_PROJECT_DATABASE_CONFIG <- "database.toml"

getCalledManualStartSubmoduleDirs <- function(
  command_line_args = NULL,
  manual_start_submodule_dirs = list.dirs(
    DATAPROCESSOR_MANUAL_START_PATH,
    recursive = FALSE
  )
) {
  if (is.null(command_line_args)) {
    command_line_args <- commandArgs(trailingOnly = TRUE)
  }
  normalized_arguments <- gsub(
    "-",
    "_",
    tolower(command_line_args),
    fixed = TRUE
  )
  manual_start_submodule_dirs[
    tolower(basename(manual_start_submodule_dirs)) %in% normalized_arguments
  ]
}

# Keep database names as text; the generic CLI helper converts dates and numbers.
getManualStartDatabaseName <- function(command_line_args, parameter = "db-name") {
  if (!length(command_line_args)) return(NULL)
  prefix <- paste0(parameter, "=")
  database_arguments <- command_line_args[
    command_line_args == parameter | startsWith(command_line_args, prefix)
  ]
  if (!length(database_arguments)) return(NULL)
  if (
    length(database_arguments) != 1L ||
    !startsWith(database_arguments, prefix) ||
    !nzchar(trimws(substring(database_arguments, nchar(prefix) + 1L)))
  ) {
    stop(
      paste0("Specify ", parameter, "=<database_name> exactly once with a non-empty value."),
      call. = FALSE
    )
  }
  substring(database_arguments, nchar(prefix) + 1L)
}

validateManualStartInvocation <- function(
  command_line_args,
  manual_start_submodule_dirs
) {
  database_name <- getManualStartDatabaseName(command_line_args)
  called_submodule_dirs <- getCalledManualStartSubmoduleDirs(
    command_line_args,
    manual_start_submodule_dirs
  )
  if (length(called_submodule_dirs) > 1L) {
    stop(
      "Start exactly one manual Data Processor project per invocation. Selected: ",
      paste(basename(called_submodule_dirs), collapse = ", "),
      ".",
      call. = FALSE
    )
  }
  broad_consent_name <- getManualStartDatabaseName(command_line_args, "broad-consent-db-name")
  if (
    !is.null(broad_consent_name) && !identical(basename(called_submodule_dirs), "Cohort_Description") &&
    !isTRUE(loadManualSubmodule(called_submodule_dirs)$separate_sources)
  ) {
    stop("broad-consent-db-name is only valid for cohort-description or database-quality-analysis.", call. = FALSE)
  }
  if (length(called_submodule_dirs)) {
    return(called_submodule_dirs)
  }

  if (!is.null(database_name)) {
    stop(
      "db-name is only valid when starting a manual Data Processor project.",
      call. = FALSE
    )
  }
  positional_arguments <- command_line_args[
    !startsWith(command_line_args, "-") &
      !grepl("=", command_line_args, fixed = TRUE)
  ]
  if (length(positional_arguments)) {
    available_projects <- gsub(
      "_",
      "-",
      tolower(basename(manual_start_submodule_dirs)),
      fixed = TRUE
    )
    stop(
      "Unknown manual Data Processor project argument",
      if (length(positional_arguments) > 1L) "s" else "",
      ": ", paste(positional_arguments, collapse = ", "), ". ",
      "Available projects: ", paste(available_projects, collapse = ", "),
      ". Omit the project argument to run the regular Data Processor.",
      call. = FALSE
    )
  }
  if (any(startsWith(command_line_args, "database-source="))) {
    stop("database-source is only valid when starting a manual Data Processor project.", call. = FALSE)
  }
  if ("--force" %in% command_line_args) {
    stop(
      "--force is only valid when starting a manual Data Processor project.",
      call. = FALSE
    )
  }
  called_submodule_dirs
}

validateManualStartDatabaseConfig <- function(db_config, project_name) {
  required_parameters <- c(
    "DB_NAME",
    "DB_HOST",
    "DB_PORT",
    "DB_DATAPROCESSOR_USER",
    "DB_DATAPROCESSOR_PASSWORD",
    "DB_DATAPROCESSOR_SCHEMA_IN",
    "DB_DATAPROCESSOR_SCHEMA_OUT"
  )
  is_single_non_empty <- function(value) {
    length(value) == 1L &&
      !is.na(value) &&
      nzchar(trimws(as.character(value)))
  }
  invalid_parameters <- required_parameters[!vapply(
    db_config[required_parameters],
    is_single_non_empty,
    logical(1)
  )]
  if (length(invalid_parameters)) {
    stop(
      "The effective database configuration for manual project '",
      project_name,
      "' is incomplete. Missing or empty parameter",
      if (length(invalid_parameters) > 1L) "s" else "",
      ": ", paste(invalid_parameters, collapse = ", "), ". ",
      "Set DB_NAME in the project's database.toml or pass db-name=<database_name>; configure the remaining ",
      "connection values in the normal database configuration.",
      call. = FALSE
    )
  }

  db_port_text <- as.character(db_config[["DB_PORT"]])
  db_port <- suppressWarnings(as.integer(db_port_text))
  if (
    !grepl("^[0-9]+$", db_port_text) ||
    is.na(db_port) ||
    db_port < 1L ||
    db_port > 65535L
  ) {
    stop(
      "The effective DB_PORT for manual project '", project_name,
      "' must be an integer between 1 and 65535; got '",
      as.character(db_config[["DB_PORT"]]), "'.",
      call. = FALSE
    )
  }
  invisible(db_config)
}

getManualStartDatabaseError <- function(error) {
  error_message <- conditionMessage(error)
  error_message <- sub("(?s)^.*Last error:\\n", "", error_message, perl = TRUE)
  sub("(?s)\\nSQL:\\n.*$", "", error_message, perl = TRUE)
}

getManualStartDatabaseErrorHint <- function(error_message) {
  normalized_error <- tolower(error_message)
  if (grepl("database .* does not exist", normalized_error)) {
    return("The database name is not available on the selected server.")
  }
  if (grepl("password authentication failed|no password supplied", normalized_error)) {
    return("Authentication failed; check the configured user and password.")
  }
  if (grepl("no pg_hba.conf entry", normalized_error, fixed = TRUE)) {
    return("The PostgreSQL server does not permit this host/user/database connection.")
  }
  if (grepl("could not translate host name|name or service not known", normalized_error)) {
    return("The configured database host cannot be resolved.")
  }
  if (grepl("connection refused", normalized_error, fixed = TRUE)) {
    return("The database server is not reachable on the configured host and port.")
  }
  if (grepl("timed out|timeout", normalized_error)) {
    return("The connection to the database server timed out.")
  }
  if (grepl("too many connections|remaining connection slots", normalized_error)) {
    return("The database server currently has no connection slot available.")
  }
  "Check the selected database and its effective connection configuration."
}

validateManualStartDatabaseConnection <- function(db_config, project_name) {
  connection_details <- tryCatch(
    etlutils::dbGetReadOnlyQuery(
      paste0(
        "SELECT current_database() AS database_name,\n",
        "       current_user AS database_user,\n",
        "       current_schema() AS output_schema,\n",
        "       to_regclass('v_db_parameter') IS NOT NULL AS has_version_view,\n",
        "       COALESCE(has_table_privilege(current_user, ",
        "to_regclass('v_db_parameter'), 'SELECT'), FALSE) AS can_read_version_view"
      ),
      lock_id = NULL
    ),
    error = function(error) {
      database_error <- getManualStartDatabaseError(error)
      stop(
        "Manual Data Processor project '", project_name,
        "' cannot connect to selected database '", db_config[["DB_NAME"]],
        "' at ", db_config[["DB_HOST"]], ":", db_config[["DB_PORT"]],
        " as user '", db_config[["DB_DATAPROCESSOR_USER"]], "'. ",
        getManualStartDatabaseErrorHint(database_error), " ",
        "Database error: ", database_error,
        call. = FALSE
      )
    }
  )

  expected_columns <- c(
    "database_name",
    "database_user",
    "output_schema",
    "has_version_view",
    "can_read_version_view"
  )
  if (nrow(connection_details) != 1L || !all(expected_columns %in% names(connection_details))) {
    stop(
      "Could not validate selected database '", db_config[["DB_NAME"]],
      "' for manual project '", project_name,
      "': the database returned incomplete connection metadata.",
      call. = FALSE
    )
  }
  if (!identical(connection_details$database_name[[1]], db_config[["DB_NAME"]])) {
    stop(
      "Manual Data Processor project '", project_name,
      "' connected to database '", connection_details$database_name[[1]],
      "' instead of selected database '", db_config[["DB_NAME"]], "'.",
      call. = FALSE
    )
  }
  if (!identical(
    connection_details$database_user[[1]],
    db_config[["DB_DATAPROCESSOR_USER"]]
  )) {
    stop(
      "Manual Data Processor project '", project_name,
      "' connected as database user '", connection_details$database_user[[1]],
      "' instead of configured Data Processor user '",
      db_config[["DB_DATAPROCESSOR_USER"]], "'.",
      call. = FALSE
    )
  }
  if (!identical(
    connection_details$output_schema[[1]],
    db_config[["DB_DATAPROCESSOR_SCHEMA_OUT"]]
  )) {
    stop(
      "Selected database '", db_config[["DB_NAME"]],
      "' does not provide the configured Data Processor output schema '",
      db_config[["DB_DATAPROCESSOR_SCHEMA_OUT"]],
      "' for manual project '", project_name, "'.",
      call. = FALSE
    )
  }
  if (!isTRUE(connection_details$has_version_view[[1]])) {
    stop(
      "Selected database '", db_config[["DB_NAME"]],
      "' is not a compatible INTERPOLAR analysis database: required view '",
      db_config[["DB_DATAPROCESSOR_SCHEMA_OUT"]],
      ".v_db_parameter' is missing.",
      call. = FALSE
    )
  }
  if (!isTRUE(connection_details$can_read_version_view[[1]])) {
    stop(
      "The configured Data Processor user '",
      db_config[["DB_DATAPROCESSOR_USER"]],
      "' cannot read required view '",
      db_config[["DB_DATAPROCESSOR_SCHEMA_OUT"]],
      ".v_db_parameter' in selected database '", db_config[["DB_NAME"]],
      "'. Check the user's database permissions.",
      call. = FALSE
    )
  }
  invisible(connection_details)
}

getManualStartDatabaseContentType <- function() {
  content_type <- etlutils::dbGetReadOnlyQuery(
    paste0(
      "SELECT parameter_value ",
      "FROM v_db_parameter ",
      "WHERE parameter_name = 'database_content_type'"
    ),
    lock_id = NULL
  )
  if (!"parameter_value" %in% names(content_type)) {
    stop(
      "Could not validate selected database content type: ",
      "v_db_parameter returned incomplete metadata.",
      call. = FALSE
    )
  }
  if (nrow(content_type) > 1L) {
    stop(
      "Could not validate selected database content type: ",
      "v_db_parameter contains multiple database_content_type rows.",
      call. = FALSE
    )
  }
  if (!nrow(content_type)) {
    return(NA_character_)
  }
  as.character(content_type$parameter_value[[1]])
}

setManualStartDatabaseContext <- function(db_config) {
  etlutils::dbSetModuleContext(
    module_name = "dataprocessor",
    db_config = db_config,
    db_schema_base_name = "dataprocessor",
    log = FALSE
  )
}

readManualStartDatabaseConfig <- function(
  base_config_path, project_config_path, source = NULL, database_name = NULL,
  batch_config_path = NULL, batch_source = if (is.null(source)) "regular" else source
) {
  batch_section <- if (!is.null(batch_config_path)) RcppTOML::parseToml(batch_config_path)$sources[[batch_source]]
  batch_name <- batch_section$DB_NAME
  if (is.null(database_name) && !is.null(batch_name) && nzchar(trimws(batch_name))) database_name <- batch_name
  db_config <- etlutils::dbReadConfigWithOverrides(
    path_to_db_toml = base_config_path,
    path_to_override_toml = project_config_path,
    mandatory_override_parameters = if (is.null(database_name)) "DB_NAME" else character(),
    override_section = if (is.null(source)) NULL else c("sources", source)
  )
  if (!is.null(batch_section)) {
    batch_config <- etlutils::dbReadConfigWithOverrides(
      base_config_path, batch_config_path,
      override_section = c("sources", batch_source)
    )
    # Copy only explicit batch values; empty values retain the module/base configuration.
    supplied <- names(batch_section)[vapply(batch_section, function(value) nzchar(trimws(as.character(value))), logical(1))]
    db_config[supplied] <- batch_config[supplied]
  }
  if (!is.null(database_name)) db_config[["DB_NAME"]] <- database_name
  db_config
}

configureManualStartDatabase <- function(
  config,
  command_line_args = NULL,
  manual_start_submodule_dirs = list.dirs(
    DATAPROCESSOR_MANUAL_START_PATH,
    recursive = FALSE
  )
) {
  if (is.null(command_line_args)) {
    command_line_args <- commandArgs(trailingOnly = TRUE)
  }
  called_submodule_dirs <- validateManualStartInvocation(
    command_line_args,
    manual_start_submodule_dirs
  )
  if (!length(called_submodule_dirs)) {
    return(invisible(NULL))
  }
  project_name <- basename(called_submodule_dirs[[1]])

  project_db_config_path <- file.path(
    called_submodule_dirs[[1]],
    DATAPROCESSOR_PROJECT_DATABASE_CONFIG
  )
  if (!file.exists(project_db_config_path)) {
    stop(
      "Manual Data Processor projects require a database.toml file in their ",
      "project directory. Copy R-dataprocessor/submodules/manual_start/",
      "database_example.toml to ", project_db_config_path, " and set DB_NAME.",
      call. = FALSE
    )
  }

  source_sections <- RcppTOML::parseToml(project_db_config_path)$sources
  source_args <- command_line_args[startsWith(command_line_args, "database-source=")]
  if (length(source_args) > 1L) stop("Specify database-source only once.", call. = FALSE)
  if (is.null(source_sections)) {
    if (length(source_args)) stop("database-source requires named sources in database.toml.", call. = FALSE)
    source_names <- "default"
  } else {
    if (
      !is.list(source_sections) || !length(source_sections) ||
      any(!grepl("^[a-z][a-z0-9_]*$", names(source_sections)))
    ) {
      stop("Database sources must have non-empty lowercase names.", call. = FALSE)
    }
    source_names <- names(source_sections)
    if (length(source_args)) {
      selected <- sub("^database-source=", "", source_args)
      if (!selected %in% source_names) stop("Unknown database-source: ", selected, call. = FALSE)
      source_names <- selected
    }
  }
  database_name <- getManualStartDatabaseName(command_line_args)
  broad_consent_name <- getManualStartDatabaseName(command_line_args, "broad-consent-db-name")
  paired_sources <- (identical(project_name, "Cohort_Description") || isTRUE(loadManualSubmodule(called_submodule_dirs)$separate_sources)) &&
    setequal(names(source_sections), c("regular", "broad_consent"))
  if (!is.null(broad_consent_name) && (!paired_sources || !"broad_consent" %in% source_names)) {
    stop("broad-consent-db-name requires the Broad Consent source.", call. = FALSE)
  }
  if (!is.null(database_name) && length(source_names) > 1L && !paired_sources) {
    stop("Use database-source=<name> with db-name when multiple sources are configured.", call. = FALSE)
  }
  if (!is.null(database_name) && !is.null(broad_consent_name) && identical(source_names, "broad_consent")) {
    stop("Specify only one database override for the selected Broad Consent source.", call. = FALSE)
  }
  batch_config_path <- Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_CONFIG", unset = "")
  if (!nzchar(batch_config_path)) batch_config_path <- NULL
  # Resolve and validate every selected configuration before connecting or analysing.
  databases <- setNames(lapply(source_names, function(source) {
    override <- if (source == "broad_consent" && !is.null(broad_consent_name)) {
      broad_consent_name
    } else if (length(source_names) == 1L || source == "regular") {
      database_name
    }
    db_config <- readManualStartDatabaseConfig(
      config[["PATH_TO_DB_CONFIG_TOML"]], project_db_config_path,
      source = if (is.null(source_sections)) NULL else source,
      database_name = override, batch_config_path = batch_config_path,
      batch_source = if (is.null(source_sections)) Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_SOURCE", "regular") else source
    )
    validateManualStartDatabaseConfig(db_config, project_name)
    db_config
  }), source_names)
  identities <- vapply(databases, function(db) paste(db$DB_HOST, db$DB_PORT, db$DB_NAME, sep = "/"), character(1))
  if (anyDuplicated(identities)) stop("Named database sources must select distinct databases.", call. = FALSE)
  force_database <- "--force" %in% command_line_args
  content_types <- character(length(databases))
  for (index in seq_along(databases)) {
    db_config <- databases[[index]]
    setManualStartDatabaseContext(db_config)
    validateManualStartDatabaseConnection(db_config, project_name)
    database_content_type <- getManualStartDatabaseContentType()
    content_types[index] <- database_content_type
    if (!identical(database_content_type, "pseudonymized_snapshot") && !force_database) {
      stop(
        "Manual Data Processor projects must run on a pseudonymized snapshot database by default. ",
        "Use --force only when running this project on another database is intentional.",
        call. = FALSE
      )
    }
    message("Manual Data Processor project '", project_name, "' database verified: ", db_config[["DB_NAME"]])
  }
  if (length(databases) > 1L) setManualStartDatabaseContext(databases[[1]])
  result <- databases[[1]]
  if (!is.null(source_sections)) {
    attr(result, "sources") <- databases
    attr(result, "content_types") <- setNames(content_types, source_names)
  }
  invisible(result)
}
