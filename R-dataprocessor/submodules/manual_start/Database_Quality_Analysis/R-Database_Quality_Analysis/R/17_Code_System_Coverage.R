coverageCaseJoinSql <- function(source) {
  case_ref <- codeSummaryReferenceSql(codeSummaryFieldSql(source$fields, "case_id"), "Encounter")
  paste0(
    " JOIN cases ON cases.case_id=", case_ref, " AND cases.age_group='ge18'",
    " CROSS JOIN LATERAL (SELECT 'all' AS scope UNION ALL SELECT 'interpolar' WHERE cases.is_filtered) scopes"
  )
}

# Build the independent population from case membership, before inspecting any coding.
coveragePopulationSql <- function(source, medication_target = FALSE) {
  id <- codeSummaryFieldSql(source$fields, "resource_id")
  if (medication_target) {
    id <- codeSummaryReferenceSql(codeSummaryFieldSql(source$fields, "medication_ref"), "Medication")
  }
  paste0(
    "SELECT DISTINCT ", id, " AS id, scope FROM ", quoteTable(source$schema, source$view),
    " s", coverageCaseJoinSql(source), " WHERE ", id, " IS NOT NULL"
  )
}

# Project only evidence on the configured path. Unknown URIs never leave the database.
coverageCodingSql <- function(source, systems, selection, scoped) {
  field <- function(name) codeSummaryFieldSql(source$fields, name)
  system <- field("system")
  code <- field("code")
  matched <- vapply(source$reports, function(report) {
    uris <- vapply(systems[[report]], quoteSqlString, character(1))
    paste0("WHEN ", system, " IN (", paste(uris, collapse = ","), ") THEN ", quoteSqlString(report))
  }, character(1))
  paste0(
    "SELECT DISTINCT ", if (scoped) "scope,", field("resource_id"), " AS id, CASE WHEN ", system, " IS NOT NULL AND ",
    code, " IS NOT NULL THEN CASE ", paste(matched, collapse = " "), " ELSE 'Other system' END END AS label, ",
    "COALESCE(", paste(vapply(c("system", "code", "version", "display"), field, character(1)), collapse = ","),
    ") IS NOT NULL AS has_coding FROM ", quoteTable(source$schema, source$view),
    " s", selection
  )
}

buildCoverageQuery <- function(resource, sources, medications, links, systems, cases) {
  first <- sources[[1]]
  is_medication <- resource == "Medication"
  usage_link <- Filter(function(link) link$resource == resource, links)
  if (is_medication) {
    targets <- vapply(links, coveragePopulationSql, character(1), medication_target = TRUE)
    id <- codeSummaryFieldSql(first$fields, "resource_id")
    population <- paste0(
      "SELECT DISTINCT ", id, " AS id,t.scope FROM (", paste(targets, collapse = " UNION ALL "),
      ") t JOIN ", quoteTable(first$schema, first$view), " s ON t.id='Medication/' || ", id
    )
  } else {
    population <- coveragePopulationSql(first)
  }
  ctes <- c(paste0("cases AS (", cases, ")"), paste0("population AS (", population, ")"))
  direct <- vapply(sources, function(source) {
    selection <- if (is_medication) {
      paste0(" JOIN population ON population.id=", codeSummaryFieldSql(source$fields, "resource_id"))
    } else coverageCaseJoinSql(source)
    coverageCodingSql(source, systems, selection, scoped = TRUE)
  }, character(1))
  evidence <- paste0("SELECT d.*,false AS unresolved FROM (", paste(direct, collapse = " UNION ALL "), ") d")
  if (length(usage_link)) {
    link <- usage_link[[1]]
    raw_ref <- codeSummaryFieldSql(link$fields, "medication_ref")
    ref <- codeSummaryReferenceSql(raw_ref, "Medication")
    id <- codeSummaryFieldSql(link$fields, "resource_id")
    ctes <- c(ctes, paste0(
      "refs AS (SELECT DISTINCT scope,", id, " AS id,split_part(", ref, ",'/',2) AS target FROM ",
      quoteTable(link$schema, link$view), " s", coverageCaseJoinSql(link), " WHERE ", raw_ref, " IS NOT NULL AND ",
      id, " IN (SELECT id FROM population))"
    ))
    linked <- vapply(medications, function(source) {
      selection <- paste0(" WHERE ", codeSummaryFieldSql(source$fields, "resource_id"), " IN (SELECT target FROM refs)")
      coverageCodingSql(source, systems, selection, scoped = FALSE)
    }, character(1))
    evidence <- paste0(
      evidence, " UNION ALL SELECT r.scope,r.id,m.label,m.has_coding,m.id IS NULL FROM refs r LEFT JOIN (",
      paste(linked, collapse = " UNION ALL "), ") m ON m.id=r.target"
    )
  }
  paste0(
    "WITH ", paste(ctes, collapse = ", "), ", evidence AS (", evidence, "), classified AS (",
    "SELECT p.scope,p.id,COALESCE(string_agg(DISTINCT e.label,' + ' ORDER BY e.label),",
    "CASE WHEN bool_or(e.unresolved) THEN 'Unresolved reference' WHEN bool_or(e.has_coding) ",
    "THEN 'Incomplete coding only' ELSE 'No coding' END) AS combination ",
    "FROM population p LEFT JOIN evidence e ON e.id=p.id AND e.scope=p.scope GROUP BY p.scope,p.id) ",
    "SELECT scope,combination,count(*) AS n FROM classified GROUP BY scope,combination ",
    "UNION ALL SELECT scope,'Total',count(DISTINCT id) FROM population GROUP BY scope"
  )
}

createCoverageSheet <- function(metadata, config, query_fun = etlutils::dbGetReadOnlyQuery, table_description = NULL) {
  if (is.null(table_description)) {
    table_description <- etlutils::loadTableDescriptionFile(table_description_path = config$code_summary_table_description)
  }
  description <- data.table::copy(table_description)
  etlutils::fillNAWithLastRowValue(description, "RESOURCE")
  configured <- expandCodeSummarySources(config$code_summary_sources, description)
  sources <- resolveCodeSummarySources(metadata, config, description)
  sources <- lapply(sources, function(source) {
    source$fields["display"] <- resolveCodeSummaryPath(
      description[RESOURCE == source$resource],
      metadata[TABLE_FAMILY == "FHIR" & TABLE_NAME == tolower(source$resource)], paste0(source$coding, "/display")
    )
    source
  })
  links <- resolveCodeSummaryMedicationLinks(metadata, description, config)
  by_resource <- function(items) split(items, vapply(items, `[[`, character(1), "resource"))
  expected <- by_resource(configured)
  resolved <- by_resource(sources)
  usage <- vapply(config$code_summary_medication_links, `[[`, character(1), "resource")
  scoped_links <- Filter(function(link) !is.na(link$fields[["case_id"]]), links)
  resolved_usage <- names(by_resource(scoped_links))
  has_ip <- !is.na(getFilteredScopeMainEncounterSubquery(metadata))
  cases <- buildCodeSummaryCaseGroupsQuery(metadata, parseCodeSummaryExports(config$code_summary_exports), has_ip, description)
  complete <- function(resource) length(resolved[[resource]]) == length(expected[[resource]])
  sheets <- lapply(names(expected), function(resource) {
    available <- complete(resource) && !is.na(cases)
    if (resource == "Medication") {
      available <- available && length(links) > 0L && all(usage %in% resolved_usage)
    } else if (available) {
      available <- all(vapply(resolved[[resource]], function(source) !is.na(source$fields[["case_id"]]), logical(1)))
    }
    if (
      resource %in% usage) available <- available && resource %in% resolved_usage &&
      length(resolved$Medication) > 0L && complete("Medication")
      if (!available) return(data.table::data.table(resource, combination = "Unavailable", all = NA_real_, interpolar = NA_real_))
      query <- buildCoverageQuery(resource, resolved[[resource]], resolved$Medication, links, config$code_summary_systems, cases)
      counts <- data.table::as.data.table(runLoggedQuery(
          query,
          query_fun = query_fun, config = config,
          label = paste("Code system coverage", resource), lock_id = getDatabaseQualityAnalysisLockId(config, "calculate code summary")
          ))
      combinations <- sort(setdiff(unique(counts$combination), "Total"))
      result <- data.table::data.table(resource, combination = c(combinations, "Total"))
      for (variant in c("all", "interpolar")
    ) {
      rows <- counts[counts$scope == variant, ]
      values <- as.numeric(rows$n[match(result$combination, rows$combination)])
      values[is.na(values)] <- 0
      if (sum(utils::head(values, -1L)) != utils::tail(values, 1L)) stop("Coverage total mismatch for ", resource, " ", variant)
      if (variant == "interpolar" && !has_ip) values[] <- NA_real_
      result[, (variant) := values]
    }
    result
  })
  data.table::rbindlist(sheets)
}
