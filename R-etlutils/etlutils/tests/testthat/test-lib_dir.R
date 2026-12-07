test_that("createDIRS creates a cache without a previous module run", {
  test_dir <- tempfile("etlutils-create-dirs-")
  dir.create(test_dir)
  old_working_directory <- setwd(test_dir)
  on.exit(setwd(old_working_directory), add = TRUE)

  module_dirs <- expect_no_warning(createDIRS("first_run"))

  expect_true(is.na(module_dirs[["last_local_dir"]]))
  expect_true(dir.exists(file.path("outputLocal", "first_run", "cache")))
})

test_that("createDIRS moves an existing cache to the next module run", {
  test_dir <- tempfile("etlutils-create-dirs-")
  dir.create(test_dir)
  old_working_directory <- setwd(test_dir)
  on.exit(setwd(old_working_directory), add = TRUE)

  createDIRS("repeated_run")
  cache_file <- file.path("outputLocal", "repeated_run", "cache", "cached-value.txt")
  writeLines("cached", cache_file)

  module_dirs <- expect_no_warning(createDIRS("repeated_run"))

  expect_true(dir.exists(module_dirs[["last_local_dir"]]))
  expect_true(file.exists(file.path("outputLocal", "repeated_run", "cache", "cached-value.txt")))
})

test_that("input repository paths resolve with and without a dot prefix", {
  test_dir <- tempfile("etlutils-input-repo-")
  input_repo_root <- file.path(test_dir, "Input-Repo")
  configured_path <- file.path(input_repo_root, "custom-source")
  target_dir <- file.path(configured_path, "LOINC_Mapping")
  sibling_target <- file.path(input_repo_root, "unused-copy", "LOINC_Mapping")
  dir.create(target_dir, recursive = TRUE)
  dir.create(sibling_target, recursive = TRUE)
  old_working_directory <- setwd(test_dir)
  on.exit(setwd(old_working_directory), add = TRUE)

  expect_equal(
    getInputRepoRootPath("Input-Repo/custom-source"),
    normalizePath(input_repo_root)
  )
  expect_equal(
    getInputRepoRootPath("./Input-Repo/custom-source"),
    normalizePath(input_repo_root)
  )
  expect_equal(
    findUniqueInputRepoPath("Input-Repo/custom-source", "LOINC_Mapping", "directory"),
    normalizePath(target_dir)
  )
})

test_that("input repository lookup falls back upwards and rejects ambiguity", {
  test_dir <- tempfile("etlutils-input-repo-")
  input_repo_root <- file.path(test_dir, "Input-Repo")
  configured_path <- file.path(input_repo_root, "configured", "nested")
  first_target <- file.path(input_repo_root, "source-a", "LOINC_Mapping")
  target_above_input_repo <- file.path(test_dir, "outside", "LOINC_Mapping")
  dir.create(configured_path, recursive = TRUE)
  dir.create(first_target, recursive = TRUE)
  dir.create(target_above_input_repo, recursive = TRUE)

  expect_equal(
    findUniqueInputRepoPath(configured_path, "LOINC_Mapping", "directory"),
    normalizePath(first_target)
  )

  second_target <- file.path(input_repo_root, "source-b", "LOINC_Mapping")
  dir.create(second_target, recursive = TRUE)
  expect_error(
    findUniqueInputRepoPath(configured_path, "LOINC_Mapping", "directory"),
    "Multiple input repository paths named 'LOINC_Mapping'"
  )
  expect_true(is.na(findUniqueInputRepoPath(
    configured_path,
    "not-present.xlsx",
    "file",
    required = FALSE
  )))
})

test_that("workers share prepared module directories and the next standalone run archives them", {
  test_dir <- tempfile("etlutils-shared-run-")
  dir.create(test_dir)
  previous_directory <- setwd(test_dir)
  on.exit(
    {
      setwd(previous_directory)
      unlink(test_dir, recursive = TRUE)
    },
    add = TRUE
  )
  rlang::local_bindings(
    MODULE_NAME = "dataprocessor", MODULE_DIRS = NULL,
    GLOBAL_TIMEZONE = "UTC", MAX_DIR_COUNT = 1L, .env = .GlobalEnv
  )
  write_report <- function(source) {
    directory <- file.path(getModuleDirNames(NULL)$global_dir, "reports", "cohort_description", source)
    dir.create(directory, recursive = TRUE)
    writeLines(source, file.path(directory, "cohort_manifest.csv"))
    cat("Source:", source, "\n")
  }
  run_dirs <- createDIRS("dataprocessor", manual_output = TRUE)
  expect_length(list.files(run_dirs$global_dir, all.files = TRUE, no.. = TRUE), 0L)
  for (source in c("broad_consent", "regular")) {
    startModule(list(), prepared_dirs = run_dirs, log_prefix = paste0("dataprocessor-", source))
    tryCatch(write_report(source), finally = endLogging())
  }

  savePerformance()
  expect_false(dir.exists(file.path(run_dirs$global_dir, "performance")))
  expect_true(file.exists(file.path(run_dirs$local_dir, "performance", "Performance_informations.tsv")))
  reports <- file.path("reports", "cohort_description", c("broad_consent", "regular"), "cohort_manifest.csv")
  logs <- file.path("log", c("dataprocessor-broad_consent-log.txt", "dataprocessor-regular-log.txt"))
  expect_true(all(file.exists(file.path(run_dirs$global_dir, reports))))
  expect_true(all(file.exists(file.path(run_dirs$local_dir, logs))))
  expect_identical(list.dirs("outputGlobal", recursive = FALSE, full.names = FALSE), "dataprocessor")
  expect_identical(list.dirs("outputLocal", recursive = FALSE, full.names = FALSE), "dataprocessor")

  old_archive <- file.path(c("outputGlobal", "outputLocal"), "dataprocessor_2000-01-01_00-00-00")
  for (directory in old_archive) dir.create(directory)
  startModule(list())
  endLogging()
  archived <- getModuleDirNames(NULL)
  expect_false(any(dir.exists(old_archive)))
  expect_true(all(file.exists(file.path(archived$last_global_dir, reports))))
  expect_true(all(file.exists(file.path(archived$last_local_dir, logs))))
  expect_false(any(file.exists(file.path(archived$global_dir, reports))))
  expect_true(file.exists(file.path(archived$local_dir, "log", "dataprocessor-log.txt")))
  savePerformance()
  expect_true(file.exists(file.path(archived$local_dir, "performance", "Performance_informations.tsv")))
  expect_true(file.exists(file.path(archived$global_dir, "performance", "Performance_informations.tsv")))
  expect_setequal(
    list.dirs(archived$global_dir, full.names = FALSE, recursive = FALSE),
    c("performance", "requests", "tables", "reports")
  )
})

test_that("batch workers isolate Data Processor output from single analysis runs", {
  withr::local_envvar(c(INTERPOLAR_DATAPROCESSOR_BATCH_JOB = "cohort-description"))
  dirs <- getModuleDirNames("dataprocessor")
  expect_identical(dirs$global_dir, file.path(
    "outputLocal", "dataprocessor", ".work", "cohort-description", "staging"
  ))
  expect_identical(dirs$local_dir, file.path(dirname(dirs$global_dir), "local"))
  expect_identical(dirs$local_full_cache_dir_name, file.path("outputLocal", "dataprocessor", "cache"))
  expect_identical(getModuleDirNames("cds2db")$global_dir, file.path("outputGlobal", "cds2db"))
})
