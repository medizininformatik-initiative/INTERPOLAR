dqaReference <- function(directory) {
  con <- gzfile(file.path(directory, "dqa-reference.json.gz"), "rb")
  on.exit(close(con))
  ref <- jsonlite::fromJSON(con, simplifyVector = FALSE)
  fields <- list()
  visit <- function(node, resource) {
    if (length(node$fields)) {
      fields[[length(fields) + 1L]] <<- data.table::data.table(
        resource = resource, element = unlist(node$fields), fhir_path = node$path
      )
    }
    for (child in node$children) visit(child, resource)
  }
  for (resource in names(ref$schemas)) visit(ref$schemas[[resource]], resource)
  ref$fields <- unique(data.table::rbindlist(fields))
  ref
}

dqaProfiles <- function(counts, ref) {
  table <- merge(counts, ref$fields, by = c("resource", "element"), all.x = TRUE, sort = FALSE)
  table[, mapping_status := ifelse(is.na(fhir_path), "nicht zugeordnet", "CDS-Pfad gegen R4 aufgelöst")]
  labels <- data.table::rbindlist(ref$frontend$items, fill = TRUE)
  table[labels, on = c("resource", "element"), COLUMN_DESCRIPTION := i.description]
  table[, description_source := ifelse(!is.na(COLUMN_DESCRIPTION), "Tabellenbeschreibung", NA_character_)]
  table[, .(
    site, sheet, resource, element, fhir_path, COLUMN_DESCRIPTION, description_source, resource_count,
    resource_denominator, base_element, source_file, snapshot, mapping_status
  )]
}

dqaDensity <- function(profiles) {
  profiles[,
    {
      base <- resource_denominator[1L]
      paths <- unique(stats::na.omit(fhir_path))
      parents <- sub("[.][^.]+$", "", paths)
      eligible <- !is.na(fhir_path) & !grepl("^[^.]+[.](id|meta|identifier)([.]|$)", fhir_path) &
        !fhir_path %in% parents & !duplicated(fhir_path) & !duplicated(fhir_path, fromLast = TRUE)
      if (sheet[1L] == "Frontend") eligible <- !grepl("(^|_)(id|pid|redcap|record_id)(_|$)", element)
      known <- eligible & is.finite(resource_count) & is.finite(base) & base > 0 & resource_count >= 0 &
        resource_count <= base & resource_count == floor(resource_count)
      total <- if (any(known)) sum(resource_count[known]) else NA_real_
      .(
        resource_ids = base, eligible_fields = sum(eligible), known_fields = sum(known),
        unassessed_fields = sum(eligible & !known), field_id_presences = total, mean_filled_fields = total / base,
        note = "Summe gültiger Feld-ID-Counts / Ressourcen-IDs. Unbekannte Felder ausgeschlossen."
      )
    },
    by = .(site, sheet, resource, snapshot, source_file)
  ]
}

dqaDistributions <- function(elements, ref) {
  elements[, values_publishable := dqaPublishable(element, value_type)]
  postal <- grepl("(^|_)(postalcode|postal_code|postcode|zip_code|zipcode|plz)$", elements$element, ignore.case = TRUE)
  elements[postal, values_publishable := FALSE]
  elements[, metadata_invalid_fields := trimws(paste(
    ifelse(!is.na(distinct_values) & nzchar(distinct_values) & is.na(dqaNumber(distinct_values)), "DISTINCT_VALUES", ""),
    ifelse(!is.na(empty) & nzchar(empty) & is.na(dqaNumber(empty)), "EMPTY", "")
  ))]
  elements[, distinct_values := dqaNumber(distinct_values)]
  elements[, empty := dqaNumber(empty)]
  elements[, scope := "Werteexport: Kohortenfilter nicht dokumentiert"]
  statistics <- c("min", "q1", "median", "q3", "max", "avg", "se", "sd")
  for (field in statistics) elements[!values_publishable | get(field) == "", (field) := NA_character_]
  rows <- bins <- values <- vector("list", nrow(elements))
  keys <- c("site", "domain", "resource", "element")
  if (anyDuplicated(elements, by = keys)) stop("Duplicate DQA element")
  for (i in seq_len(nrow(elements))) {
    parsed <- parseDqaDistribution(elements$value_counts[i], elements$element[i])
    status <- if (is.null(parsed)) "nicht gemeldet" else if (!nrow(parsed)) "Parserfehler" else "gelesen"
    total <- if (!is.null(parsed) && nrow(parsed) > 0L) sum(parsed$count) else NA_real_
    elements[i, distribution_status := status]
    elements[i, reported_value_count_sum := total]
    elements[i, duplicate_value_groups := sum(duplicated(parsed$value))]
    if (length(parsed)) parsed[is.na(count), value := "Unterdrückte Kleingruppe"]
    if (postal[i] && length(parsed)) {
      parsed <- parsed[is.finite(count) & count >= 6]
      elements[i, values_publishable := TRUE]
    }
    if (!isTRUE(elements$values_publishable[i])) next
    item <- elements[i]
    item[, value_counts := NULL]
    if (!length(parsed)) parsed <- data.table::data.table(value = character(), count = numeric(), information_class = character())
    if (!postal[i]) rows[[i]] <- reviewDqaElement(item, parsed, ref$ranges)
    if (!nrow(parsed)) next
    parsed[, reported_value_count_sum := total]
    parsed[, share_reported_values := if (isTRUE(total > 0)) count / total else NA_real_]
    values[[i]] <- cbind(item[, ..keys], parsed)
    if (postal[i]) next
    histogram <- dqaHistogram(item, parsed)
    if (length(histogram)) bins[[i]] <- cbind(item[, ..keys], histogram)
  }
  elements[, value_counts := NULL]
  list(
    elements = elements, values = data.table::rbindlist(values), bins = data.table::rbindlist(bins),
    rows = data.table::rbindlist(rows, fill = TRUE)
  )
}

dqaSummaryPattern <- "((Database_Quality_Analysis_)?(Count_Summary[^/]*[.]xlsx|Value_Summary[^/]*[.]zip)|Value_Summary/[^/]+/[^/]+[.]csv)$"

readDqaRun <- function(run) {
  extracted <- dir.exists(run$archive)
  # Only ZIP members may have an extra enclosing directory. Never mix sibling runs.
  pattern <- paste0(if (extracted) "^" else "^([^/]+/)?", dqaSummaryPattern)
  readReportArchive(run$archive, pattern, function(directory, members) {
    counts <- grep("[.]xlsx$", members, value = TRUE)
    zipped <- grep("[.]zip$", members, value = TRUE)
    csv <- grep("[.]csv$", members, value = TRUE)
    if (length(counts) > 1L || length(zipped) > 1L || (length(csv) && length(zipped))) stop("Ambiguous DQA components")
    result <- list()
    if (length(counts)) result$counts <- readDqaCounts(file.path(directory, counts))
    if (length(zipped)) result$values <- readReportArchive(file.path(directory, zipped), "^([^/]+/)?[^/]+/[^/]+[.]csv$", readDqaValues)
    if (length(csv)) result$values <- readDqaValues(directory, csv)
    stamp <- reportRunTimes(basename(run$path))
    snapshot <- if (is.na(stamp)) "" else format(as.POSIXct(stamp, origin = "1970-01-01", tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ")
    for (kind in names(result)) {
      data.table::set(result[[kind]], j = "site", value = run$group)
      data.table::set(result[[kind]], j = "snapshot", value = snapshot)
      data.table::set(result[[kind]], j = "source_file", value = run$path)
    }
    result$sources <- data.table::data.table(
      site = run$group, kind = names(result), snapshot = snapshot, relative_path = run$path, path = run$path,
      date_basis = if (extracted) "Ordnername" else "Dateiname des Lauf-ZIPs",
      bytes = if (extracted) NA_real_ else file.size(run$archive),
      sha256 = if (extracted) NA_character_ else digest::digest(file = run$archive, algo = "sha256"),
      selected = TRUE, status = ifelse(vapply(result, nrow, integer(1)) > 0L, "gelesen", "Leer"), delivery_note = "", run_archive = !extracted,
      run_member = c(counts, zipped, if (length(csv)) "Value_Summary/")
    )
    result
  })
}

buildDqaData <- function(runs, ref, deliveries = NULL) {
  if (anyDuplicated(runs$group)) stop("Select one run per group")
  if (is.null(deliveries)) deliveries <- lapply(seq_len(nrow(runs)), function(i) readDqaRun(runs[i, ]))
  for (i in which(vapply(deliveries, is.null, logical(1)))) {
    deliveries[[i]] <- list(sources = data.table::data.table(
      site = runs$group[i], kind = c("counts", "values"), snapshot = "", relative_path = runs$path[i],
      path = runs$path[i], status = "Nicht lesbar", selected = FALSE, run_member = ""
    ))
  }
  collect <- function(key) data.table::rbindlist(lapply(deliveries, "[[", key), fill = TRUE)
  sources <- collect("sources")
  counts <- collect("counts")
  values <- collect("values")
  report <- list(
    generated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"), source_root = "Relative Archivpfade",
    sites = as.list(runs$group), sources = sources, source_inventory = sources, count_scope_definitions = list(),
    count_view_settings = list(), frontend_reference = ref$frontend[names(ref$frontend) != "items"],
    profiles = list(), resources = list(), information_density = list(), elements = list(), bins = list(),
    values = list(), pooled = list(), declared_profiles = list(), schemas = list()
  )
  count_content <- value_content <- NULL
  rows <- list()
  if (nrow(counts)) {
    report$profiles <- dqaProfiles(counts, ref)
    report$resources <- unique(counts[, .(site, sheet, resource, base_element, resource_count = resource_denominator, snapshot, source_file)])
    report$information_density <- dqaDensity(report$profiles)
    count_content <- counts[, .(
      kind = "counts", domain = sub(" .*", "", sheet[1]), tables = data.table::uniqueN(resource),
      element_rows = .N
    ), by = .(site, scope = sheet, source_file)]
  }
  if (nrow(values)) {
    data <- dqaDistributions(values, ref)
    rows <- data$rows
    report[c("elements", "values", "bins")] <- data[c("elements", "values", "bins")]
    report$pooled <- poolDqaValues(data$elements, data$values)
    value_content <- data$elements[, .(
      kind = "values", tables = data.table::uniqueN(resource), value_rows = .N,
      reported_value_counts = sum(reported_value_count_sum, na.rm = TRUE)
    ), by = .(site, domain, scope, source_file)]
  }
  # An empty data.table serialises as an object in some jsonlite versions.
  if (!NROW(rows)) rows <- list()
  for (key in c("values", "bins")) if (!NROW(report[[key]])) report[[key]] <- list()
  report$contents <- data.table::rbindlist(list(count_content, value_content), fill = TRUE)
  if (!nrow(report$contents)) report$contents <- list()
  resources <- unique(c(counts$resource, values$resource))
  report$schemas <- ref$schemas[intersect(names(ref$schemas), resources)]
  for (name in setdiff(resources, names(report$schemas))) {
    fields <- unique(c(if (nrow(counts)) counts[resource == name, element], if (nrow(values)) values[resource == name, element]))
    children <- lapply(fields, function(field) list(
      id = paste(name, field, sep = "."), key = field,
      path = paste(name, field, sep = "."), children = list(), fields = list(field)
    ))
    report$schemas[[name]] <- list(
      id = name, key = name, path = name, children = children,
      fields = list(), domain = if (endsWith(name, "_fe")) "Frontend" else "FHIR"
    )
  }
  statistical_values <- if (length(report$values) && NROW(rows) > 0L) {
    report$values[rows, on = c("site", "domain", "resource", "element"), nomatch = NULL, .(site, domain, resource, element, value, count, information_class)]
  } else list()
  list(descriptive = report, statistics = list(
    view = "statistics", title = "Statistische Plausibilität", rows = rows, sources = sources,
    generated_at = report$generated_at, values = statistical_values
  ))
}
