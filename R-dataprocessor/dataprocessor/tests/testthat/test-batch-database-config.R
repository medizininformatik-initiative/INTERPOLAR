test_that("batch database names respect per-source CLI priority and module fallback", {
  root <- withr::local_tempdir()
  withr::local_dir(root)
  single <- file.path(DATAPROCESSOR_MANUAL_START_PATH, "Example")
  paired <- file.path(DATAPROCESSOR_MANUAL_START_PATH, "Paired")
  dir.create(single, recursive = TRUE)
  dir.create(file.path(paired, "manual"), recursive = TRUE)
  writeLines("separate_sources <- TRUE", file.path(paired, "manual", "Run.R"))
  writeLines('DB_NAME = "ip_single"', file.path(single, "database.toml"))
  writeLines(c(
    "[sources.regular]", 'DB_NAME = "ip_module_regular"',
    "[sources.broad_consent]", 'DB_NAME = "ip_module_bc"'
  ), file.path(paired, "database.toml"))
  config <- file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml")
  commands <- NULL
  testthat::local_mocked_bindings(runManualAnalyses = function(script_path, jobs) {
    commands <<- jobs
    0L
  })
  write_batch <- function(regular, broad) writeLines(c(
    'analyses = ["example", "paired"]',
    "[sources.regular]", paste0('DB_NAME = "', regular, '"'),
    "[sources.broad_consent]", paste0('DB_NAME = "', broad, '"')
  ), config)
  write_batch("ip_batch_regular", "ip_batch_bc")
  expect_identical(runAnalysisBatch("worker.R"), 0L)
  expect_true("db-name=ip_batch_regular" %in% commands$example)
  expect_false(any(startsWith(commands$example, "broad-consent-db-name=")))
  expect_true("db-name=ip_batch_regular" %in% commands[["paired-regular"]])
  expect_true("db-name=ip_batch_bc" %in% commands[["paired-broad-consent"]])
  expect_identical(attr(commands$example, "batch_config_path"), normalizePath(config))
  for (source in c("regular", "broad_consent")) {
    parameter <- if (source == "regular") "db-name" else "broad-consent-db-name"
    runAnalysisBatch("worker.R", paste0(parameter, "=ip_cli"))
    job <- paste0("paired-", gsub("_", "-", source))
    expect_true("db-name=ip_cli" %in% commands[[job]])
    other <- if (source == "regular") "paired-broad-consent" else "paired-regular"
    expect_true(paste0("db-name=ip_batch_", if (source == "regular") "bc" else "regular") %in% commands[[other]])
  }
  write_batch("ip_batch_regular", "")
  runAnalysisBatch("worker.R")
  expect_identical(attr(commands[["paired-broad-consent"]], "requested_database"), "ip_module_bc")
  write_batch("", "")
  runAnalysisBatch("worker.R")
  expect_identical(as.vector(commands$example), "example")
  expect_identical(attr(commands[["paired-regular"]], "requested_database"), "ip_module_regular")
  writeLines('analyses = ["example", "paired"]', config)
  runAnalysisBatch("worker.R")
  expect_identical(attr(commands[["paired-broad-consent"]], "requested_database"), "ip_module_bc")
  # A standalone invocation cannot pick up the batch configuration.
  write_batch("ip_batch_regular", "ip_batch_bc")
  processDataCommandLine("worker.R", "example")
  expect_identical(commands$example, "example")
})

# Capture the actual job arguments at the boundary before worker processes start.
planBroadConsentBatch <- function(module, database, separate_sources = FALSE) {
  path <- file.path(DATAPROCESSOR_MANUAL_START_PATH, module)
  dir.create(file.path(path, "manual"), recursive = TRUE)
  writeLines(database, file.path(path, "database.toml"))
  if (separate_sources) writeLines("separate_sources <- TRUE", file.path(path, "manual", "Run.R"))
  writeLines(c(
    sprintf('analyses = ["%s"]', gsub("_", "-", tolower(module))),
    "[sources.broad_consent]", 'DB_NAME = "ip_batch_bc"'
  ), file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml"))
  testthat::local_mocked_bindings(runManualAnalyses = function(script_path, commands) commands)
  runAnalysisBatch("worker.R")
}

test_that("a flat DQA module retains its regular source with a central Broad Consent name", {
  withr::local_dir(withr::local_tempdir())
  jobs <- planBroadConsentBatch("Database_Quality_Analysis", 'DB_NAME = "ip_module_regular"', TRUE)
  expect_setequal(names(jobs), paste0("database-quality-analysis-", c("regular", "broad-consent")))
  regular <- jobs[["database-quality-analysis-regular"]]
  expect_identical(attr(regular, "requested_database"), "ip_module_regular")
  expect_identical(as.vector(regular), "database-quality-analysis")
  expect_true("db-name=ip_batch_bc" %in% jobs[["database-quality-analysis-broad-consent"]])
})

test_that("a regular-only cohort module ignores the central Broad Consent name", {
  withr::local_dir(withr::local_tempdir())
  jobs <- planBroadConsentBatch("Cohort_Description", c("[sources.regular]", 'DB_NAME = "ip_module_regular"'))
  expect_identical(as.vector(jobs[["cohort-description"]]), "cohort-description")
})

test_that("batch source configuration rejects malformed and unknown parameters", {
  config <- withr::local_tempfile(fileext = ".toml")
  for (bad in c(
    '[sources.other]\nDB_NAME = "ip_test"', "[sources.regular]\nDB_NAME = 123",
    '[sources.regular]\nDB_NAME = ["a", "b"]', '[sources.regular]\nDB_NAM = "typo"',
    '[sources]\nregular = "invalid"'
  )) {
    writeLines(c('analyses = ["example"]', bad), config)
    expect_error(readBatchAnalyses(config, "Example"), "[Bb]atch")
  }
})

test_that("batch connection overrides reuse module configuration and CLI names", {
  root <- withr::local_tempdir()
  base <- file.path(root, "base.toml")
  project <- file.path(root, "database.toml")
  batch <- file.path(root, "batch.toml")
  writeLines(c(
    'DB_NAME = "live"', 'DB_HOST = "base_host"', "DB_PORT = 5432",
    'DB_DATAPROCESSOR_USER = "reader"', 'DB_DATAPROCESSOR_PASSWORD = "synthetic"'
  ), base)
  writeLines(c('DB_NAME = "ip_module"', 'DB_HOST = "module_host"'), project)
  writeLines(c(
    "[sources.regular]", 'DB_NAME = "ip_batch"', 'DB_HOST = "batch_host"',
    'DB_PORT = ""'
  ), batch)
  result <- readManualStartDatabaseConfig(base, project, batch_config_path = batch)
  expect_identical(result$DB_NAME, "ip_batch")
  expect_identical(result$DB_HOST, "batch_host")
  expect_identical(result$DB_PORT, 5432L)
  expect_identical(result$DB_DATAPROCESSOR_USER, "reader")
  expect_identical(readManualStartDatabaseConfig(base, project,
    database_name = "ip_cli", batch_config_path = batch
  )$DB_NAME, "ip_cli")
  expect_identical(readManualStartDatabaseConfig(base, project)$DB_HOST, "module_host")
  # A batch name also works with the deliberately empty module template.
  writeLines('DB_NAME = ""', project)
  expect_identical(readManualStartDatabaseConfig(base, project, batch_config_path = batch)$DB_NAME, "ip_batch")
})

test_that("batch workers receive connection settings and failure archives record selected names", {
  database_code <- normalizePath(testthat::test_path("..", "..", "R", "00_Manual_Project_Database.R"))
  root <- withr::local_tempdir()
  withr::local_dir(root)
  project <- file.path(DATAPROCESSOR_MANUAL_START_PATH, "Example")
  dir.create(project, recursive = TRUE)
  writeLines('DB_NAME = "ip_module"', file.path(project, "database.toml"))
  writeLines(c('DB_NAME = "live"', 'DB_HOST = "base_host"'), "base.toml")
  writeLines(
    c(
      'analyses = ["example"]', "[sources.regular]",
      'DB_NAME = "ip_batch"', 'DB_HOST = "batch_host"'
    ),
    file.path(DATAPROCESSOR_MANUAL_START_PATH, "batch.toml")
  )
  testthat::local_mocked_bindings(init = function() list())
  testthat::local_mocked_bindings(
    getReleaseVersion = function() "2.3.0",
    createDIRS = function(...) {
      dirs <- list(global_dir = "outputGlobal/dataprocessor", local_dir = "outputLocal/dataprocessor")
      dir.create(dirs$global_dir, recursive = TRUE)
      dir.create(file.path(dirs$local_dir, "log"), recursive = TRUE)
      dirs
    }, .package = "etlutils"
  )
  writeLines(c(
    paste0("source(", deparse(database_code), ")"),
    "args <- commandArgs(trailingOnly = TRUE)",
    paste0("project <- ", deparse(file.path(project, "database.toml"))),
    'db <- readManualStartDatabaseConfig("base.toml", project,',
    "  database_name = getManualStartDatabaseName(args),",
    '  batch_config_path = Sys.getenv("INTERPOLAR_DATAPROCESSOR_BATCH_CONFIG"))',
    'stopifnot(db$DB_HOST == "batch_host")',
    'writeLines(db$DB_NAME, "selected.txt")',
    "quit(status = 1L)"
  ), "worker.R")
  for (arguments in list(character(), "db-name=ip_cli")) {
    unlink(c("outputLocal", "outputGlobal"), recursive = TRUE)
    expect_identical(runAnalysisBatch("worker.R", arguments), 1L)
    expected <- if (length(arguments)) "ip_cli" else "ip_batch"
    expect_identical(readLines("selected.txt"), expected)
    archives <- list.files("outputGlobal/dataprocessor", full.names = TRUE)
    expect_length(archives, 1L)
    extracted <- file.path(root, "extracted")
    utils::unzip(archives, exdir = extracted, overwrite = TRUE)
    summary <- data.table::fread(file.path(extracted, "run_summary.csv"))
    expect_identical(summary$requested_database, expected)
    expect_identical(summary$status, "failed")
  }
})

test_that("named sources load their own batch connections during database configuration", {
  root <- withr::local_tempdir()
  project <- file.path(root, "Paired")
  dir.create(file.path(project, "manual"), recursive = TRUE)
  writeLines("separate_sources <- TRUE", file.path(project, "manual", "Run.R"))
  base <- file.path(root, "base.toml")
  batch <- file.path(root, "batch.toml")
  writeLines(c(
    'DB_NAME = "live"', 'DB_HOST = "base_host"', "DB_PORT = 5432",
    'DB_DATAPROCESSOR_USER = "reader"', 'DB_DATAPROCESSOR_PASSWORD = "synthetic"',
    'DB_DATAPROCESSOR_SCHEMA_IN = "db2dataprocessor_in"',
    'DB_DATAPROCESSOR_SCHEMA_OUT = "db2dataprocessor_out"'
  ), base)
  writeLines(c(
    "[sources.regular]", 'DB_NAME = "ip_module_regular"',
    "[sources.broad_consent]", 'DB_NAME = "ip_module_bc"'
  ), file.path(project, "database.toml"))
  writeLines(c(
    "[sources.regular]", 'DB_NAME = "ip_batch_regular"', 'DB_HOST = "regular_host"',
    "[sources.broad_consent]", 'DB_NAME = "ip_batch_bc"', 'DB_HOST = "bc_host"'
  ), batch)
  withr::local_envvar(INTERPOLAR_DATAPROCESSOR_BATCH_CONFIG = batch)
  testthat::local_mocked_bindings(
    setManualStartDatabaseContext = function(...) NULL,
    validateManualStartDatabaseConnection = function(...) NULL,
    getManualStartDatabaseContentType = function() "pseudonymized_snapshot"
  )
  result <- configureManualStartDatabase(
    list(PATH_TO_DB_CONFIG_TOML = base),
    c("paired", "db-name=ip_cli"), project
  )
  sources <- attr(result, "sources")
  expect_identical(sources$regular$DB_NAME, "ip_cli")
  expect_identical(sources$regular$DB_HOST, "regular_host")
  expect_identical(sources$broad_consent$DB_NAME, "ip_batch_bc")
  expect_identical(sources$broad_consent$DB_HOST, "bc_host")
  # Older separate-source modules have one flat database.toml for both jobs.
  writeLines('DB_NAME = "ip_legacy"', file.path(project, "database.toml"))
  withr::local_envvar(INTERPOLAR_DATAPROCESSOR_BATCH_SOURCE = "broad_consent")
  result <- configureManualStartDatabase(
    list(PATH_TO_DB_CONFIG_TOML = base),
    c("paired", "db-name=ip_batch_bc"), project
  )
  expect_identical(result$DB_NAME, "ip_batch_bc")
  expect_identical(result$DB_HOST, "bc_host")
})
