# Interpret only counts with an explicit, unique resource grouping anchor.
readDqaCounts <- function(path) {
  sheets <- openxlsx::getSheetNames(path)
  supported <- intersect(sheets, c("FHIR", "FHIR INTERPOLAR", "Frontend", "Other", "FHIR Encounter", "FHIR Encounter INTERPOLAR"))
  if (!length(supported)) stop("No supported Count sheets")
  verified <- grepl("^Database_Quality_Analysis.*Count_Summary", basename(path), ignore.case = TRUE)
  tables <- lapply(supported, function(sheet) {
    table <- data.table::as.data.table(openxlsx::read.xlsx(path, sheet = sheet, sep.names = " ", check.names = FALSE))
    if (!all(c("TABLE_NAME", "COLUMN_NAME") %in% names(table))) stop("Missing Count headers in ", sheet)
    if (!"USED_AS_GROUPING_FOR" %in% names(table)) table[, USED_AS_GROUPING_FOR := ""]
    count_available <- "count per resource_id" %in% names(table)
    if (!count_available) table[, "count per resource_id" := NA_character_]
    if (!"COLUMN_DESCRIPTION" %in% names(table)) table[, COLUMN_DESCRIPTION := NA_character_]
    table[trimws(TABLE_NAME) == "", TABLE_NAME := NA_character_]
    etlutils::fillNAWithLastRowValue(table, "TABLE_NAME")
    table <- table[!is.na(COLUMN_NAME) & nzchar(trimws(COLUMN_NAME)), .(
      resource = TABLE_NAME, element = COLUMN_NAME, COLUMN_DESCRIPTION = as.character(COLUMN_DESCRIPTION),
      anchor = grepl("(^|;[ ]*)count per resource_id(;|$)", USED_AS_GROUPING_FOR),
      raw = as.character(`count per resource_id`)
    )]
    table[, resource_count := suppressWarnings(as.numeric(raw))]
    table[!is.finite(resource_count) | resource_count < 0 | resource_count != floor(resource_count), resource_count := NA_real_]
    table[, base_element := if (sum(anchor) == 1L) element[anchor] else NA_character_, by = resource]
    if (verified && count_available && !startsWith(sheet, "FHIR Encounter")) {
      table[, restore := {
        base <- resource_count[anchor]
        length(base) == 1L && !anyDuplicated(element) && (
          (is.finite(base) && base > 0 && base == floor(base)) ||
            ((is.na(raw[anchor]) || raw[anchor] == "" || isTRUE(base == 0)) && !any(resource_count > 0, na.rm = TRUE))
        )
      }, by = resource]
      table[restore & (is.na(raw) | raw == ""), resource_count := 0]
    }
    table[, resource_denominator := if (sum(anchor) == 1L) resource_count[anchor] else NA_real_, by = resource]
    table[, sheet := sheet]
    table
  })
  data.table::rbindlist(tables, fill = TRUE)
}

dqaPublishable <- function(element, type) {
  field <- tolower(element)
  blocked <- c(
    "(^|_)(id|pid|identifier|ref|name|vorname|nachname|gebdat|zimmernr|address|postalcode|telecom|phone|email|fax|note|author|description|beschreibung|kommentar|bemerkung|notiz|freitext)(_|$)",
    "recorder|asserter|performer|bewerter|birthdate|deceaseddatetime|redcap_record|record_id|sonst",
    "_(text|oth|klin[12]|valuestring|abatementstring|onsetstring|additional_values)$|^fall_aufn_diag$",
    "(notiz|kommentar|bemerkung|beschreibung)[0-9]*(_|$)"
  )
  !grepl(paste(blocked, collapse = "|"), field) & ifelse(
    endsWith(field, "_display"), grepl("_(code|class|category|status|type)_display$", field),
    tolower(type) %in% c("text", "numeric", "boolean", "datetime", "date")
  )
}

parseDqaDistribution <- function(text, element) {
  if (is.na(text) || !nzchar(trimws(text))) return(NULL)
  pattern <- "(?:^|;[[:space:]]*)(?:'((?:[^']|'')*)'|([^';][^;]*?)):[[:space:]]*(<5|[0-9]+)(?=[[:space:]]*(?:;|$))"
  parts <- stringr::str_match_all(text, pattern)[[1L]]
  if (!nrow(parts) || nzchar(trimws(gsub(pattern, "", text, perl = TRUE), whitespace = "[ ;\\t\\r\\n]"))) {
    return(data.table::data.table())
  }
  values <- ifelse(is.na(parts[, 2L]), trimws(parts[, 3L]), gsub("''", "'", parts[, 2L], fixed = TRUE))
  tokens <- tolower(trimws(values))
  kind <- data.table::fcase(
    grepl("^other *[(]count *< *5[)]$", tokens) | parts[, 4L] == "<5", "Unterdrückte Kleingruppe",
    tokens %in% c("", "null", "none", "nan", "n/a", "na", "-", "nicht angegeben", "not available"), "Platzhalter / leerer Text",
    rep(grepl("dataabsentreason", element), length(tokens)), "Dokumentierter Fehlgrund",
    tokens %in% c("unknown", "unbekannt", "not known"), "Unbekannt-Angabe",
    default = "Explizite Ausprägung"
  )
  data.table::data.table(value = values, count = suppressWarnings(as.numeric(parts[, 4L])), information_class = kind)
}

readDqaValues <- function(directory, members) {
  rows <- lapply(members, function(member) {
    table <- data.table::fread(file.path(directory, member), colClasses = "character", na.strings = NULL)
    if (!all(c("COLUMN_NAME", "VALUE_COUNTS") %in% names(table))) stop("Missing Value headers in ", member)
    headers <- c("COLUMN_NAME", "VALUE_TYPE", "DATA_TYPE", "DISTINCT_VALUES", "EMPTY", "MIN", "Q1", "MEDIAN", "Q3", "MAX", "AVG", "SE", "SD", "VALUE_COUNTS")
    for (field in setdiff(headers, names(table))) table[, (field) := NA_character_]
    table <- table[!is.na(COLUMN_NAME) & nzchar(trimws(COLUMN_NAME)), ..headers]
    data.table::setnames(table, c("element", tolower(headers[-1L])))
    table[, resource := tools::file_path_sans_ext(basename(member))]
    table[, domain := basename(dirname(member))]
    table[, member := member]
    table
  })
  data.table::rbindlist(rows)
}
