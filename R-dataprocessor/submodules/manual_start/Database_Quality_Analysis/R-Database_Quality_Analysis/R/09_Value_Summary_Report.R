DATABASE_QUALITY_ANALYSIS_TEXT_VALUE_MIN_COUNT <- 5L
DATABASE_QUALITY_ANALYSIS_VALUE_SUMMARY_COLUMNS <- c(
  "COLUMN_NAME",
  "DATA_TYPE",
  "VALUE_TYPE",
  "DISTINCT_VALUES",
  "VALUE_COUNTS",
  "MIN",
  "MAX",
  "AVG",
  "MEDIAN",
  "Q1",
  "Q3",
  "SE",
  "EMPTY"
)

#' Classify a column for value summary output
#'
#' Maps database data types to text, numeric or datetime summary handling.
getValueSummaryType <- function(data_type) {
  data_type <- tolower(data_type)
  if (grepl("timestamp|date|time", data_type)) {
    return("datetime")
  }
  if (grepl("integer|bigint|smallint|numeric|decimal|double precision|real", data_type)) {
    return("numeric")
  }
  "text"
}

#' Format a text value count
#'
#' Formats one text value and its count for compact display.
formatValueCountLabel <- function(value) {
  value <- gsub("\r\n|\r|\n", "\\n", value)
  value <- gsub("'", "''", value, fixed = TRUE)
  paste0("'", value, "'")
}

#' Format text value counts
#'
#' Formats frequent text values and suppresses rare values below the threshold.
formatValueCounts <- function(values, counts, min_count = DATABASE_QUALITY_ANALYSIS_TEXT_VALUE_MIN_COUNT) {
  common_indexes <- which(counts >= min_count)
  rare_count <- sum(counts[counts < min_count], na.rm = TRUE)
  parts <- character()
  if (length(common_indexes)) {
    common_order <- order(-counts[common_indexes], values[common_indexes])
    common_indexes <- common_indexes[common_order]
    parts <- paste0(formatValueCountLabel(values[common_indexes]), ": ", formatGlobalCount(counts[common_indexes]))
  }
  if (rare_count > 0L) {
    parts <- c(parts, paste0("Other (count < ", min_count, "): ", formatGlobalCount(rare_count)))
  }
  paste(parts, collapse = "; ")
}

#' Create an empty value summary table
#'
#' Returns an empty value summary table with the expected output columns.
createEmptyValueSummaryRows <- function() {
  data.table::data.table(
    COLUMN_NAME = character(),
    DATA_TYPE = character(),
    VALUE_TYPE = character(),
    DISTINCT_VALUES = integer(),
    VALUE_COUNTS = character(),
    MIN = character(),
    MAX = character(),
    AVG = character(),
    MEDIAN = character(),
    Q1 = character(),
    Q3 = character(),
    SE = numeric(),
    EMPTY = integer()
  )
}

#' Format a value summary output value
#'
#' Converts values to stable character output for CSV writing.
formatValueSummaryOutputValue <- function(value) {
  if (inherits(value, "POSIXt")) {
    return(format(value, "%Y-%m-%d %H:%M:%S", tz = "UTC", usetz = FALSE))
  }
  as.character(value)
}

#' Normalize value summary column classes
#'
#' Ensures value summary rows have stable column types before binding.
normalizeValueSummaryColumnClasses <- function(rows) {
  character_columns <- c("MIN", "MAX", "AVG", "MEDIAN", "Q1", "Q3")
  for (column_name in intersect(character_columns, names(rows))) {
    rows[, (column_name) := formatValueSummaryOutputValue(get(column_name))]
  }
  if ("DISTINCT_VALUES" %in% names(rows)) {
    rows[, DISTINCT_VALUES := as.integer(DISTINCT_VALUES)]
  }
  if ("VALUE_COUNTS" %in% names(rows)) {
    rows[, VALUE_COUNTS := as.character(VALUE_COUNTS)]
  }
  if ("SE" %in% names(rows)) {
    rows[, SE := as.numeric(SE)]
  }
  if ("EMPTY" %in% names(rows)) {
    rows[, EMPTY := as.integer(EMPTY)]
  }
  rows
}

#' Get configured table families for value summaries
#'
#' Returns the table families that should be included in the value summary archive.
getValueSummaryTableFamilies <- function(config) {
  table_families <- config$value_summary_table_families
  if (is.null(table_families)) {
    return("FHIR")
  }
  table_families[nzchar(table_families)]
}

#' Get value summary suppression patterns
#'
#' Returns configured regex patterns for columns whose values should be suppressed.
getValueSummarySuppressedColumnPatterns <- function(config, table_family = NULL) {
  patterns <- config$value_summary_suppressed_column_patterns
  if (is.list(patterns) && !is.character(patterns)) {
    if (is.null(table_family) || is.null(patterns[[table_family]])) {
      return(character())
    }
    patterns <- patterns[[table_family]]
  }
  if (is.null(patterns)) {
    return(character())
  }
  patterns[nzchar(patterns)]
}

#' Check whether a column stores plural value details
#'
#' Detects columns whose names end in _values. These can be enabled explicitly
#' for value summaries even when the default suppression patterns hide them.
isValueSummaryValuesColumn <- function(column_name) {
  grepl("_values$", column_name)
}

#' Check whether value details should be suppressed
#'
#' Tests a column name against the configured value suppression patterns. Columns
#' ending in _values can be included with an explicit command-line/config flag.
shouldSuppressValueSummaryValues <- function(column_name, config, table_family = NULL) {
  if (
    isTRUE(config$include_value_summary_values_columns) &&
    isValueSummaryValuesColumn(column_name)
  ) {
    return(FALSE)
  }

  patterns <- getValueSummarySuppressedColumnPatterns(config, table_family)
  if (!length(patterns)) {
    return(FALSE)
  }
  any(vapply(patterns, grepl, logical(1), x = column_name))
}

#' Find the resource ID column for value summaries
#'
#' Returns the configured or inferred resource ID column used for distinct counts.
getValueSummaryResourceIdColumn <- function(table_metadata, config) {
  grouping_columns <- tryCatch(
    inferGroupingColumns(table_metadata, config),
    error = function(error) {
      logProgress(
        "Skipping value details for table ",
        table_metadata$TABLE_NAME[[1]],
        ": ",
        conditionMessage(error),
        "."
      )
      return(NULL)
    }
  )
  if (is.null(grouping_columns)) {
    return(NA_character_)
  }
  resource_id_column <- grouping_columns[["resource_id"]]
  if (is.na(resource_id_column) || !resource_id_column %in% table_metadata$COLUMN_NAME) {
    logProgress(
      "Skipping value details for table ",
      table_metadata$TABLE_NAME[[1]],
      ": no resource_id grouping column available."
    )
    return(NA_character_)
  }
  resource_id_column
}

#' Create one value summary row
#'
#' Creates an initialized output row for one table column and value type.
createValueSummaryRow <- function(table_metadata, column_name, value_type) {
  column_metadata <- table_metadata[COLUMN_NAME == column_name][1]
  data.table::data.table(
    COLUMN_NAME = column_name,
    DATA_TYPE = column_metadata$DATA_TYPE,
    VALUE_TYPE = value_type,
    DISTINCT_VALUES = NA_integer_,
    VALUE_COUNTS = NA_character_,
    MIN = NA_character_,
    MAX = NA_character_,
    AVG = NA_character_,
    MEDIAN = NA_character_,
    Q1 = NA_character_,
    Q3 = NA_character_,
    SE = NA_real_,
    EMPTY = NA_integer_
  )
}

#' Build the text value summary query
#'
#' Builds a resource-based text value count query for one table batch.
buildTextValueSummaryQuery <- function(table_metadata, data_columns, resource_id_column, row_filter_condition = NA_character_) {
  missing_columns <- setdiff(data_columns, table_metadata$COLUMN_NAME)
  if (length(missing_columns)) {
    stop(
      "Columns do not exist in table ",
      table_metadata$TABLE_NAME[[1]],
      ": ",
      paste(missing_columns, collapse = ", "),
      ".",
      call. = FALSE
    )
  }

  data_columns <- intersect(data_columns, table_metadata$COLUMN_NAME)
  if (!length(data_columns)) {
    return(NA_character_)
  }

  table_ref <- quoteTable(
    table_metadata$VIEW_SCHEMA[[1]],
    table_metadata$VIEW_NAME[[1]]
  )
  resource_id_ref <- quoteQualifiedIdentifier("s", resource_id_column)
  value_aliases <- paste0("value_", seq_along(data_columns))
  source_projections <- vapply(seq_along(data_columns), function(index) {
    paste0(
      quoteQualifiedIdentifier("s", data_columns[[index]]), "::text AS ",
      quoteIdentifier(value_aliases[[index]])
    )
  }, character(1))
  value_rows <- vapply(seq_along(data_columns), function(index) {
    paste0("(", index, ", NULLIF(", quoteQualifiedIdentifier("s", value_aliases[[index]]), ", ''))")
  }, character(1))
  column_rows <- vapply(seq_along(data_columns), function(index) {
    paste0("(", index, ", ", quoteSqlString(data_columns[[index]]), ")")
  }, character(1))

  # Rank resource IDs once so the expanded value stream sorts compact integer
  # keys instead of repeating long IDs and column names. NULL IDs stay uncounted;
  # NULLS LAST makes the largest non-NULL rank equal the distinct resource count.
  # The second grouping set counts filled resources independently of their values,
  # preserving resources that contain both empty and filled rows for a field.
  paste0(
    "WITH source_rows AS MATERIALIZED (SELECT CASE WHEN ", resource_id_ref,
    " IS NOT NULL THEN DENSE_RANK() OVER (ORDER BY ", resource_id_ref,
    " NULLS LAST) END AS resource_key, ", paste(source_projections, collapse = ", "),
    " FROM ", table_ref, " s", getOptionalWhereClause(row_filter_condition), "), ",
    "resource_total AS (SELECT COALESCE(MAX(resource_key), 0) AS total FROM source_rows), ",
    "value_counts AS MATERIALIZED (SELECT v.column_id, v.value, ",
    "COUNT(DISTINCT s.resource_key) AS count, GROUPING(v.value) AS is_total ",
    "FROM source_rows s CROSS JOIN LATERAL (VALUES ", paste(value_rows, collapse = ", "),
    ") v(column_id, value) WHERE v.value IS NOT NULL ",
    "GROUP BY GROUPING SETS ((v.column_id, v.value), (v.column_id))), ",
    "counts AS (SELECT column_id, value, count FROM value_counts WHERE is_total = 0 ",
    "UNION ALL SELECT c.column_id, NULL::text, t.total - COALESCE(v.count, 0) ",
    "FROM (VALUES ", paste(column_rows, collapse = ", "), ") c(column_id, column_name) ",
    "CROSS JOIN resource_total t LEFT JOIN value_counts v ",
    "ON c.column_id = v.column_id AND v.is_total = 1) SELECT ",
    quoteSqlString(table_metadata$TABLE_FAMILY[[1]]), " AS ", quoteIdentifier("TABLE_FAMILY"), ", ",
    quoteSqlString(table_metadata$TABLE_NAME[[1]]), " AS ", quoteIdentifier("TABLE_NAME"), ", ",
    "c.column_name AS ", quoteIdentifier("COLUMN_NAME"), ", value AS ", quoteIdentifier("VALUE"), ", ",
    "count::integer AS ", quoteIdentifier("COUNT"), " FROM counts JOIN (VALUES ",
    paste(column_rows, collapse = ", "), ") c(column_id, column_name) USING (column_id) ",
    "ORDER BY column_name, count DESC, value"
  )
}

#' Build a filtered aggregate expression
#'
#' Wraps a SQL aggregate expression in a FILTER clause.
getFilteredAggregate <- function(aggregate_expression, filled_condition) {
  paste0("(", aggregate_expression, " FILTER (WHERE ", filled_condition, "))")
}

#' Build statistic summary expressions
#'
#' Creates SQL expressions for numeric or datetime distribution statistics.
getStatisticSummaryExpressions <- function(column_ref, value_type, filled_condition) {
  if (identical(value_type, "datetime")) {
    numeric_expression <- paste0("EXTRACT(EPOCH FROM ", column_ref, ")::double precision")
    datetime_from_epoch <- function(aggregate_expression) {
      paste0(
        "('epoch'::timestamp + ",
        getFilteredAggregate(aggregate_expression, filled_condition),
        " * INTERVAL '1 second')"
      )
    }
    standard_error <- paste0(
      getFilteredAggregate(paste0("STDDEV_SAMP(", numeric_expression, ")"), filled_condition),
      " / NULLIF(SQRT(",
      getFilteredAggregate(paste0("COUNT(", numeric_expression, ")"), filled_condition),
      "), 0)"
    )
    return(list(
      MIN = getFilteredAggregate(paste0("MIN(", column_ref, ")"), filled_condition),
      MAX = getFilteredAggregate(paste0("MAX(", column_ref, ")"), filled_condition),
      AVG = datetime_from_epoch(paste0("AVG(", numeric_expression, ")")),
      SE = standard_error,
      MEDIAN = datetime_from_epoch(paste0(
        "PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY ",
        numeric_expression,
        ")"
      )),
      Q1 = datetime_from_epoch(paste0(
        "PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY ",
        numeric_expression,
        ")"
      )),
      Q3 = datetime_from_epoch(paste0(
        "PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY ",
        numeric_expression,
        ")"
      ))
    ))
  }

  numeric_expression <- paste0(column_ref, "::double precision")
  standard_error <- paste0(
    getFilteredAggregate(paste0("STDDEV_SAMP(", numeric_expression, ")"), filled_condition),
    " / NULLIF(SQRT(",
    getFilteredAggregate(paste0("COUNT(", numeric_expression, ")"), filled_condition),
    "), 0)"
  )
  list(
    MIN = getFilteredAggregate(paste0("MIN(", numeric_expression, ")"), filled_condition),
    MAX = getFilteredAggregate(paste0("MAX(", numeric_expression, ")"), filled_condition),
    AVG = getFilteredAggregate(paste0("AVG(", numeric_expression, ")"), filled_condition),
    SE = standard_error,
    MEDIAN = getFilteredAggregate(
      paste0("PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY ", numeric_expression, ")"),
      filled_condition
    ),
    Q1 = getFilteredAggregate(
      paste0("PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY ", numeric_expression, ")"),
      filled_condition
    ),
    Q3 = getFilteredAggregate(
      paste0("PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY ", numeric_expression, ")"),
      filled_condition
    )
  )
}

#' Build a value summary aggregate query
#'
#' Builds a batched aggregate query and alias map for statistic-like summaries.
buildValueSummaryAggregateQuery <- function(
  table_metadata,
  data_columns,
  resource_id_column,
  get_expressions_fun,
  row_filter_condition = NA_character_
) {
  missing_columns <- setdiff(data_columns, table_metadata$COLUMN_NAME)
  if (length(missing_columns)) {
    stop(
      "Columns do not exist in table ",
      table_metadata$TABLE_NAME[[1]],
      ": ",
      paste(missing_columns, collapse = ", "),
      ".",
      call. = FALSE
    )
  }

  data_columns <- intersect(data_columns, table_metadata$COLUMN_NAME)
  if (!length(data_columns)) {
    return(list(query = NA_character_, alias_map = data.table::data.table()))
  }

  table_alias <- "source_row"
  table_ref <- quoteTable(
    table_metadata$VIEW_SCHEMA[[1]],
    table_metadata$VIEW_NAME[[1]]
  )
  resource_id_ref <- quoteQualifiedIdentifier(table_alias, resource_id_column)
  select_parts <- character()
  alias_rows <- list()
  alias_index <- 0L

  for (column_name in data_columns) {
    column_ref <- quoteQualifiedIdentifier(table_alias, column_name)
    expressions <- get_expressions_fun(column_ref, resource_id_ref)

    for (result_column in names(expressions)) {
      alias_index <- alias_index + 1L
      alias <- paste0("value_summary_", alias_index)
      select_parts <- c(select_parts, paste0(expressions[[result_column]], " AS ", quoteIdentifier(alias)))
      alias_rows[[length(alias_rows) + 1L]] <- data.table::data.table(
        COLUMN_NAME = column_name,
        result_column = result_column,
        alias = alias
      )
    }
  }

  list(
    query = paste0(
      "SELECT\n  ",
      paste(select_parts, collapse = ",\n  "),
      "\nFROM ",
      table_ref,
      " ",
      quoteIdentifier(table_alias), getOptionalWhereClause(row_filter_condition)
    ),
    alias_map = data.table::rbindlist(alias_rows, use.names = TRUE)
  )
}

#' Build statistic value summary query
#'
#' Builds min, max, average, standard error and quantile summaries.
buildStatisticValueSummaryQuery <- function(table_metadata, data_columns, value_type, resource_id_column, row_filter_condition = NA_character_) {
  buildValueSummaryAggregateQuery(
    table_metadata,
    data_columns,
    resource_id_column,
    row_filter_condition = row_filter_condition,
    get_expressions_fun = function(column_ref, resource_id_ref) {
      filled_condition <- paste0(column_ref, " IS NOT NULL")
      expressions <- getStatisticSummaryExpressions(column_ref, value_type, filled_condition)
      # Repeated rows for one resource must not release statistics for a small group.
      filled_resources <- paste0("COUNT(DISTINCT NULLIF(", resource_id_ref, "::text, '')) FILTER (WHERE ", filled_condition, ")")
      expressions <- lapply(expressions, function(expression) {
        paste0("CASE WHEN ", filled_resources, " >= 5 THEN ", expression, " END")
      })
      expressions$DISTINCT_VALUES <- paste0(
        "COUNT(DISTINCT ",
        column_ref,
        ") FILTER (WHERE ",
        filled_condition,
        ")::integer"
      )
      expressions$EMPTY <- paste0(
        "(COUNT(DISTINCT ",
        resource_id_ref,
        ") - COUNT(DISTINCT ",
        resource_id_ref,
        ") FILTER (WHERE ",
        filled_condition,
        "))::integer"
      )
      expressions
    }
  )
}

#' Build suppressed value summary query
#'
#' Builds distinct-value and empty counts without exposing individual values.
buildSuppressedValueSummaryQuery <- function(table_metadata, data_columns, resource_id_column, row_filter_condition = NA_character_) {
  buildValueSummaryAggregateQuery(
    table_metadata,
    data_columns,
    resource_id_column,
    row_filter_condition = row_filter_condition,
    get_expressions_fun = function(column_ref, resource_id_ref) {
      filled_condition <- paste0(
        column_ref,
        " IS NOT NULL AND ",
        column_ref,
        "::text <> ",
        quoteSqlString("")
      )
      list(
        DISTINCT_VALUES = paste0(
          "COUNT(DISTINCT ",
          column_ref,
          ") FILTER (WHERE ",
          filled_condition,
          ")::integer"
        ),
        EMPTY = paste0(
          "(COUNT(DISTINCT ",
          resource_id_ref,
          ") - COUNT(DISTINCT ",
          resource_id_ref,
          ") FILTER (WHERE ",
          filled_condition,
          "))::integer"
        )
      )
    }
  )
}

#' Summarise suppressed value summary results
#'
#' Converts suppressed aggregate query results into value summary rows.
summariseSuppressedValueSummary <- function(summary_result, alias_map, table_metadata, data_columns) {
  rows <- lapply(data_columns, function(column_name) {
    column_metadata <- table_metadata[COLUMN_NAME == column_name][1]
    row <- createValueSummaryRow(table_metadata, column_name, column_metadata$VALUE_TYPE)
    column_aliases <- alias_map[COLUMN_NAME == column_name]
    for (row_index in seq_len(nrow(column_aliases))) {
      alias_row <- column_aliases[row_index]
      value <- summary_result[[alias_row$alias]][[1]]
      row[, (alias_row$result_column) := value]
    }
    row
  })
  rows <- lapply(rows, normalizeValueSummaryColumnClasses)
  data.table::rbindlist(rows, use.names = TRUE)
}

#' Summarise text value counts
#'
#' Combines text value count query output into one row per source column.
summariseTextValueCounts <- function(counts, table_metadata, data_columns) {
  rows <- lapply(data_columns, function(column_name) {
    column_counts <- counts[COLUMN_NAME == column_name]
    empty_count <- column_counts[is.na(VALUE), sum(COUNT, na.rm = TRUE)]
    value_counts <- column_counts[!is.na(VALUE)]
    value_counts <- value_counts[, .(COUNT = sum(COUNT, na.rm = TRUE)), by = VALUE]
    distinct_values <- nrow(value_counts)
    value_count_text <- NA_character_
    if (nrow(value_counts)) {
      value_count_text <- formatValueCounts(value_counts$VALUE, value_counts$COUNT)
    }
    row <- createValueSummaryRow(table_metadata, column_name, "text")
    row[, DISTINCT_VALUES := as.integer(distinct_values)]
    row[, VALUE_COUNTS := value_count_text]
    row[, EMPTY := as.integer(empty_count)]
    row
  })
  rows <- lapply(rows, normalizeValueSummaryColumnClasses)
  data.table::rbindlist(rows, use.names = TRUE)
}

#' Summarise statistic value results
#'
#' Converts statistic aggregate query results into value summary rows.
summariseStatisticValues <- function(summary_result, alias_map, table_metadata, data_columns, value_type) {
  rows <- lapply(data_columns, function(column_name) {
    row <- createValueSummaryRow(table_metadata, column_name, value_type)
    column_aliases <- alias_map[COLUMN_NAME == column_name]
    for (row_index in seq_len(nrow(column_aliases))) {
      alias_row <- column_aliases[row_index]
      value <- summary_result[[alias_row$alias]][[1]]
      row[, (alias_row$result_column) := value]
    }
    row[, EMPTY := as.integer(EMPTY)]
    row
  })
  rows <- lapply(rows, normalizeValueSummaryColumnClasses)
  data.table::rbindlist(rows, use.names = TRUE)
}

#' Create value summary reports
#'
#' Creates one CSV-ready value summary table per configured table family.
createValueSummaryReports <- function(
  metadata,
  config = list(count_batch_size = 100),
  query_fun = etlutils::dbGetReadOnlyQuery
) {
  metadata <- metadata[TABLE_FAMILY %in% getValueSummaryTableFamilies(config)]
  result <- list()
  for (table_name in unique(metadata$TABLE_NAME)) {
    table_metadata <- metadata[TABLE_NAME == table_name][order(ORDINAL_POSITION)]
    filters <- stats::setNames(NA_character_, table_name)
    for (detail in config$resource_detail_sheets) {
      if (
        !identical(detail$table_name, table_name) ||
        !all(c(detail$row_group_system_column, detail$row_group_value_column) %in% table_metadata$COLUMN_NAME)) next
        for (value in unname(detail$row_group_values)
      ) {
        filters[[paste(table_name, value, sep = "_")]] <- getDetailRowGroupCondition(detail, value)
      }
    }
    for (report_name in names(filters)) {
      result[[report_name]] <- createTableValueSummary(table_metadata, config, query_fun, filters[[report_name]])
    }
  }
  result
}

createTableValueSummary <- function(table_metadata, config, query_fun, row_filter_condition) {
  table_name <- table_metadata$TABLE_NAME[[1L]]
  count_batch_size <- config$value_summary_column_batch_size
  if (is.null(count_batch_size)) count_batch_size <- if (is.null(config$count_batch_size)) 100L else config$count_batch_size
  count_batch_size <- validatePositiveIntegerConfig(count_batch_size, "VALUE_SUMMARY_COLUMN_BATCH_SIZE")
  table_start_time <- Sys.time()
  table_metadata[, VALUE_TYPE := vapply(DATA_TYPE, getValueSummaryType, character(1))]
  table_metadata[, SUPPRESS_VALUES := vapply(
    COLUMN_NAME,
    shouldSuppressValueSummaryValues,
    logical(1),
    table_family = table_metadata$TABLE_FAMILY[[1]],
    config = config
  )]
  resource_id_column <- getValueSummaryResourceIdColumn(table_metadata, config)
  data_columns <- table_metadata$COLUMN_NAME
  column_batches <- split(data_columns, ceiling(seq_along(data_columns) / count_batch_size))
  table_rows <- list()

  logProgress(
    "Value summary for table ",
    table_name,
    " (",
    table_metadata$TABLE_FAMILY[[1]],
    "): ",
    formatCountLabel(length(data_columns), "column"),
    ", ",
    formatCountLabel(length(column_batches), "batch", "batches"),
    "."
  )

  if (is.na(resource_id_column)) {
    table_rows[[length(table_rows) + 1L]] <- data.table::rbindlist(
      lapply(data_columns, function(column_name) {
        column_metadata <- table_metadata[COLUMN_NAME == column_name][1]
        createValueSummaryRow(table_metadata, column_name, column_metadata$VALUE_TYPE)
      }),
      use.names = TRUE
    )
  } else {
    for (batch_index in seq_along(column_batches)) {
      data_column_batch <- column_batches[[batch_index]]
      batch_metadata <- table_metadata[COLUMN_NAME %in% data_column_batch]
      if (length(column_batches) > 1L) {
        logProgress(
          "Value summary for table ",
          table_name,
          ": batch ",
          batch_index,
          "/",
          length(column_batches),
          " with ",
          formatCountLabel(length(data_column_batch), "column"),
          "."
        )
      }

      suppressed_columns <- batch_metadata[VALUE_TYPE == "text" & SUPPRESS_VALUES == TRUE, COLUMN_NAME]
      if (length(suppressed_columns)) {
        suppressed_query <- buildSuppressedValueSummaryQuery(
          table_metadata,
          suppressed_columns,
          resource_id_column, row_filter_condition
        )
        suppressed_result <- runLoggedQuery(
          suppressed_query$query,
          query_fun = query_fun, config = config,
          label = paste0("Value summary ", table_name, ": batch ", batch_index, "/", length(column_batches), "; ", "suppressed text"),
          lock_id = getDatabaseQualityAnalysisLockId(
            config,
            paste0(
              "calculate database quality analysis suppressed value summary for ",
              table_name,
              " batch ",
              batch_index
            )
          )
        )
        suppressed_result <- data.table::as.data.table(suppressed_result)
        table_rows[[length(table_rows) + 1L]] <- summariseSuppressedValueSummary(
          suppressed_result,
          suppressed_query$alias_map,
          table_metadata,
          suppressed_columns
        )
      }

      text_columns <- batch_metadata[VALUE_TYPE == "text" & SUPPRESS_VALUES == FALSE, COLUMN_NAME]
      if (length(text_columns)) {
        text_query <- buildTextValueSummaryQuery(
          table_metadata,
          text_columns,
          resource_id_column, row_filter_condition
        )
        text_counts <- runLoggedQuery(
          text_query,
          query_fun = query_fun, config = config,
          label = paste0("Value summary ", table_name, ": batch ", batch_index, "/", length(column_batches), "; ", "text"),
          lock_id = getDatabaseQualityAnalysisLockId(
            config,
            paste0(
              "calculate database quality analysis text value summary for ",
              table_name,
              " batch ",
              batch_index
            )
          )
        )
        text_counts <- data.table::as.data.table(text_counts)
        table_rows[[length(table_rows) + 1L]] <- summariseTextValueCounts(
          text_counts,
          table_metadata,
          text_columns
        )
      }

      for (value_type in c("numeric", "datetime")) {
        statistic_columns <- batch_metadata[VALUE_TYPE == value_type, COLUMN_NAME]
        if (!length(statistic_columns)) {
          next
        }
        statistic_query <- buildStatisticValueSummaryQuery(
          table_metadata,
          statistic_columns,
          value_type,
          resource_id_column, row_filter_condition
        )
        statistic_result <- runLoggedQuery(
          statistic_query$query,
          query_fun = query_fun, config = config,
          label = paste0("Value summary ", table_name, ": batch ", batch_index, "/", length(column_batches), "; ", value_type),
          lock_id = getDatabaseQualityAnalysisLockId(
            config,
            paste0(
              "calculate database quality analysis ",
              value_type,
              " value summary for ",
              table_name,
              " batch ",
              batch_index
            )
          )
        )
        statistic_result <- data.table::as.data.table(statistic_result)
        table_rows[[length(table_rows) + 1L]] <- summariseStatisticValues(
          statistic_result,
          statistic_query$alias_map,
          table_metadata,
          statistic_columns,
          value_type
        )
      }
    }
  }

  if (length(table_rows)) {
    table_rows <- lapply(table_rows, normalizeValueSummaryColumnClasses)
    table_result <- data.table::rbindlist(table_rows, use.names = TRUE, fill = TRUE)
    table_result[, ORDINAL_POSITION := match(COLUMN_NAME, table_metadata$COLUMN_NAME)]
    data.table::setorder(table_result, ORDINAL_POSITION)
    table_result[, ORDINAL_POSITION := NULL]
    data.table::setcolorder(table_result, DATABASE_QUALITY_ANALYSIS_VALUE_SUMMARY_COLUMNS)
    attr(table_result, "table_family") <- table_metadata$TABLE_FAMILY[[1]]
  }

  logProgress(
    "Finished value summary for table ",
    table_name,
    " in ",
    formatDuration(table_start_time),
    "."
  )
  table_result
}

#' Sanitize a value summary file name
#'
#' Converts a resource name into a safe CSV file name.
sanitizeValueSummaryFileName <- function(value) {
  value <- gsub("[^A-Za-z0-9_.-]+", "_", value)
  value <- gsub("_+", "_", value)
  value <- gsub("^_|_$", "", value)
  if (!nzchar(value)) {
    return("resource")
  }
  value
}

#' Get the archive folder for a value summary table
#'
#' Returns the table-family folder used inside the value summary ZIP archive.
getValueSummaryArchiveFolder <- function(value_summary) {
  table_family <- attr(value_summary, "table_family", exact = TRUE)
  if (is.null(table_family) || !nzchar(table_family)) {
    return("FHIR")
  }
  sanitizeValueSummaryFileName(table_family)
}

#' Write the summary CSVs into a fresh directory for publication
writeSummaryFiles <- function(value_summaries, directory, description = NULL) {
  if (!dir.create(directory, recursive = TRUE, showWarnings = FALSE)) {
    stop("Could not create fresh summary directory: ", directory, call. = FALSE)
  }
  csv_files <- vapply(names(value_summaries), function(table_name) {
    archive_folder <- getValueSummaryArchiveFolder(value_summaries[[table_name]])
    relative_file_name <- file.path(
      archive_folder,
      paste0(sanitizeValueSummaryFileName(table_name), ".csv")
    )
    file_name <- file.path(directory, relative_file_name)
    dir.create(dirname(file_name), recursive = TRUE, showWarnings = FALSE)
    logProgress("Writing CSV ", relative_file_name, ": ", nrow(value_summaries[[table_name]]), " summary rows.")
    data.table::fwrite(
      value_summaries[[table_name]],
      file = file_name,
      sep = ",",
      na = "",
      quote = TRUE
    )
    relative_file_name
  }, character(1))

  # A code summary can contain just its README. Empty value summaries retain a CSV header.
  if (!length(csv_files) && is.null(description)) {
    csv_files <- file.path("FHIR", "FHIR_Value_Summary.csv")
    file_name <- file.path(directory, csv_files)
    dir.create(dirname(file_name), recursive = TRUE, showWarnings = FALSE)
    data.table::fwrite(
      createEmptyValueSummaryRows(),
      file = file_name,
      sep = ",",
      na = "",
      quote = TRUE
    )
  }

  if (!is.null(description)) {
    writeLines(description, file.path(directory, "README.txt"), useBytes = TRUE)
    csv_files <- c(csv_files, "README.txt")
  }

  invisible(file.path(directory, csv_files))
}

#' Export global value counts without changing the underlying numeric aggregates
writeGlobalValueSummaryFiles <- function(value_summaries, directory) {
  reports <- lapply(value_summaries, function(rows) {
    rows <- data.table::copy(rows)
    for (column in c("DISTINCT_VALUES", "EMPTY")) {
      data.table::set(rows, j = column, value = formatGlobalCount(rows[[column]]))
    }
    rows
  })
  writeSummaryFiles(reports, directory)
}
