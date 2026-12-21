# Use the workbooks shipped with the renderer, even when called from another directory.
dqaReference <- function(directory) {
  root <- normalizePath(file.path(directory, "../../../../../../.."), mustWork = TRUE)
  cds <- file.path(root, "R-cds2db/cds2db/inst/extdata/Table_Description.xlsx")
  frontend <- file.path(root, "R-db2frontend/db2frontend/inst/extdata/Frontend_Table_Description.xlsx")
  fields <- etlutils::loadTableDescriptionFile(cds)
  etlutils::fillNAWithLastRowValue(fields, "RESOURCE")
  fields <- fields[, .(
    resource = tolower(RESOURCE), element = COLUMN_NAME,
    fhir_path = paste(RESOURCE, chartr("/", ".", FHIR_EXPRESSION), sep = ".")
  )]

  labels <- etlutils::loadTableDescriptionFile(frontend, "frontend_table_description")
  etlutils::fillNAWithLastRowValue(labels, "TABLE_NAME")
  frontend_tables <- unique(labels$TABLE_NAME)
  labels[, TABLE_NAME := paste0(TABLE_NAME, "_fe")]
  snapshot <- etlutils::loadTableDescriptionFile(cds, "snapshot_extension")
  etlutils::fillNAWithLastRowValue(snapshot, "TABLE_NAME")
  snapshot[TABLE_NAME %in% frontend_tables, TABLE_NAME := paste0(TABLE_NAME, "_fe")]
  labels <- data.table::rbindlist(list(labels, snapshot), use.names = TRUE)
  labels <- labels[, .(resource = TABLE_NAME, element = COLUMN_NAME, label = COLUMN_DESCRIPTION)]

  ranges <- data.table::fread(file.path(directory, "plausibility_ranges.csv"), encoding = "UTF-8")
  limits <- Map(list, ranges$lower, ranges$upper, ranges$note)
  list(fields = fields, labels = labels, ranges = stats::setNames(limits, ranges$element))
}

# A path can have both a counted column and children. Keep fields as JSON arrays.
dqaResourceTree <- function(ref, name, exported) {
  fields <- ref$fields[resource == name]
  paths <- fields$fhir_path
  columns <- fields$element
  root <- if (length(paths)) sub("[.].*$", "", paths[1L]) else name
  # Snapshot extensions and columns from other export versions may have no FHIR path.
  extra <- setdiff(union(exported, ref$labels[resource == name, element]), columns)
  if (length(extra)) {
    paths <- c(paths, paste(root, extra, sep = "."))
    columns <- c(columns, extra)
  }
  node <- function(path, indices) {
    leaf <- paths[indices] == path
    below <- indices[!leaf]
    keys <- sub("[.].*$", "", substring(paths[below], nchar(path) + 2L))
    children <- lapply(unique(keys), function(key) node(paste(path, key, sep = "."), below[keys == key]))
    list(
      id = path, key = sub("^.*[.]", "", path), path = path,
      fields = as.list(columns[indices[leaf]]), children = children
    )
  }
  tree <- node(root, seq_along(paths))
  tree$domain <- if (endsWith(name, "_fe")) "Frontend" else "FHIR"
  tree
}
