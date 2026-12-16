#' Convert Input to POSIXct with a Specified Timezone
#'
#' A thin wrapper around `as.POSIXct` that applies a default timezone and optionally a specific input
#' format. If `format` is not provided, the format is inferred by `as.POSIXct`.
#'
#' @param x A character vector, numeric vector, or `Date` object that can be converted to a `POSIXct`
#' object.
#' @param tz A character string specifying the timezone to set. Defaults to the global variable
#' `GLOBAL_TIMEZONE`.
#' @param format An optional character string specifying the input format for `x`. If `NULL`, the
#' format will be inferred automatically.
#'
#' @return A `POSIXct` vector with the specified timezone applied.
#'
#' @examples
#' GLOBAL_TIMEZONE <- "Europe/Berlin"
#'
#' # Parse without specifying a format
#' as.POSIXctWithTimezone("1949-12-31", tz = GLOBAL_TIMEZONE)
#'
#' # Parse with explicit format
#' as.POSIXctWithTimezone(
#'   "1949-12-31 12:30:45",
#'   tz = GLOBAL_TIMEZONE,
#'   format = "%Y-%m-%d %H:%M:%S"
#' )
#'
#' # Parse a Date object
#' as.POSIXctWithTimezone(as.Date("1949-12-31"), tz = GLOBAL_TIMEZONE)
#'
#' @export
as.POSIXctWithTimezone <- function(x, tz = GLOBAL_TIMEZONE, format = NULL) {
  if (is.null(format)) {
    as.POSIXct(x, tz = tz)
  } else {
    as.POSIXct(x, tz = tz, format = format)
  }
}

#' Check Whether a Value is a Valid Timestamp String
#'
#' Validates whether character input matches one of the supported timestamp formats. Supported
#' formats are `"YYYY-MM-DD"`, `"YYYY-MM-DD HH:MM"` and `"YYYY-MM-DD HH:MM:SS"`.
#'
#' The function is vectorized and returns a logical vector indicating for each element whether it
#' matches the expected timestamp pattern. Non-character inputs always return `FALSE`.
#'
#' @param x A vector to validate. Only character values can be valid timestamps.
#'
#' @return A logical vector of the same length as `x`. Each element is `TRUE` if the corresponding
#' value matches one of the supported timestamp formats and `FALSE` otherwise.
#'
#' @examples
#' # Valid timestamps
#' isValidTimestampString("1949-12-31")
#' isValidTimestampString("1949-12-31 12:30")
#' isValidTimestampString("1949-12-31 12:30:45")
#'
#' # Vectorized usage
#' isValidTimestampString(c(
#'   "1949-12-31",
#'   "1949-12-31 12:30",
#'   "1949-12-31 12:30:45",
#'   "31.12.1949"
#' ))
#'
#' # Non-character input
#' isValidTimestampString(1:3)
#'
#' @export
isValidTimestampString <- function(x) {
  # Return FALSE for non-character inputs
  if (!is.character(x)) {
    return(rep(FALSE, length(x)))
  }

  # Check whether strings match the allowed timestamp formats
  grepl("^\\d{4}-\\d{2}-\\d{2}( \\d{2}:\\d{2}(:\\d{2})?)?$", x, perl = TRUE)
}

#' Parse Timestamp Values to POSIXct
#'
#' Parses timestamp strings with a strictly defined format and converts them to `POSIXct`.
#' Accepted string formats are `"YYYY-MM-DD"`, `"YYYY-MM-DD HH:MM"` and
#' `"YYYY-MM-DD HH:MM:SS"`.
#'
#' If the time component is incomplete, missing parts are filled automatically. A date-only string
#' will be interpreted as midnight (`00:00:00`), and a timestamp without seconds will have seconds
#' set to `"00"`.
#'
#' Character inputs that do not match the expected pattern return `NA`. If `stop_on_invalid` is
#' `TRUE`, the function throws an error instead when encountering non-missing invalid timestamps.
#' Non-character inputs are passed directly to `as.POSIXct`.
#'
#' @param x A vector containing timestamp values. Character values must match one of the supported
#' formats.
#' @param timezone A character string specifying the timezone for the resulting `POSIXct` values.
#' Defaults to the global variable `GLOBAL_TIMEZONE`.
#' @param stop_on_invalid Logical flag indicating whether the function should throw an error when
#' encountering non-missing invalid timestamp strings. Defaults to `FALSE`.
#'
#' @return A `POSIXct` vector representing the parsed timestamps.
#'
#' @examples
#' GLOBAL_TIMEZONE <- "Europe/Berlin"
#'
#' # Date only
#' parseTimestamp("1949-12-31")
#'
#' # Without seconds
#' parseTimestamp("1949-12-31 12:30")
#'
#' # Full timestamp
#' parseTimestamp("1949-12-31 12:30:45")
#'
#' # Vectorized usage
#' parseTimestamp(c(
#'   "1949-12-31",
#'   "1949-12-31 12:30",
#'   "1949-12-31 12:30:45"
#' ))
#'
#' # Invalid input returns NA
#' parseTimestamp("31.12.1949")
#'
#' # Throw an error for invalid input
#' # parseTimestamp("31.12.1949", stop_on_invalid = TRUE)
#'
#' @export
parseTimestamp <- function(x, timezone = GLOBAL_TIMEZONE, stop_on_invalid = FALSE) {
  # Handle non-character inputs using as.POSIXct directly
  if (!is.character(x)) {
    return(as.POSIXct(x, tz = timezone))
  }

  # Identify valid timestamp patterns
  valid_pattern <- isValidTimestampString(x)

  # Stop if requested and invalid non-missing inputs exist
  if (stop_on_invalid) {
    invalid_input <- !valid_pattern & !is.na(x)
    if (any(invalid_input)) {
      stop("Invalid timestamp format: ", paste(x[invalid_input], collapse = ", "))
    }
  }

  # Preallocate result vector
  result <- rep(as.POSIXct(NA, tz = timezone), length(x))

  # Work only on valid inputs
  valid_x <- x[valid_pattern]

  # Normalize to full timestamp
  date_only <- nchar(valid_x) == 10L
  minute_only <- nchar(valid_x) == 16L

  valid_x[date_only] <- paste0(valid_x[date_only], " 00:00:00")
  valid_x[minute_only] <- paste0(valid_x[minute_only], ":00")

  # Parse normalized timestamps
  result[valid_pattern] <- as.POSIXct(
    valid_x,
    tz = timezone,
    format = "%Y-%m-%d %H:%M:%S"
  )

  result
}

#' Convert Input to Date with a Specified Timezone
#'
#' A wrapper around `as.Date` that allows specifying a timezone and an optional format for parsing
#' the input.
#'
#' @param x A character vector, numeric vector, or `POSIXt` object that can be converted to a `Date`
#' object.
#' @param tz A character string specifying the timezone to set. Defaults to the global variable
#' `global_timezone`.
#' @param format An optional character string specifying the input format for `x`. If `NULL`, the
#' function allows `as.Date` to infer the format automatically. Defaults to `NULL`.
#' @param origin A character string specifying the origin date for numeric input. Required if `x`
#' is numeric. Default is `NULL`.
#'
#' @return A `Date` object with the specified timezone applied.
#'
#' @examples
#' \dontrun{
#' GLOBAL_TIMEZONE <- "Europe/Berlin"
#' as.DateWithTimezone("2025-01-01", origin = "1971-01-01")
#' as.DateWithTimezone("01/01/2025", format = "%d/%m/%Y")
#' as.DateWithTimezone(as.POSIXct("2025-01-01 00:00:00", tz = "UTC"))
#' as.DateWithTimezone(as.POSIXctWithTimezone("2020-08-14 23:00:00+05:00"))
#' as.DateWithTimezone("1949-12-31 CET")
#' as.DateWithTimezone("1949-12-31 UTC")
#' }
#' @export
as.DateWithTimezone <- function(x, tz = GLOBAL_TIMEZONE, format = NULL, origin = NULL) {
  if (is.null(format)) {
    as.Date(x, tz = tz, origin = origin)
  } else {
    as.Date(x, tz = tz, format = format, origin = origin)
  }
}

#' Count completed calendar years
#'
#' A birthday on February 29 is reached on March 1 in years without a leap day.
#' Convert timestamps to dates in the relevant time zone before calling this function.
#'
#' @param birth_date Date of birth, as a Date vector.
#' @param reference_date Date of assessment, as a Date vector.
#' @return Integer ages, negative for dates before birth and NA for missing dates.
#' @export
completedYears <- function(birth_date, reference_date) {
  birth <- as.POSIXlt(birth_date)
  reference <- as.POSIXlt(reference_date)
  before_birthday <- reference$mon < birth$mon |
    (reference$mon == birth$mon & reference$mday < birth$mday)
  reference$year - birth$year - before_birthday
}

#' Convert Time Format
#'
#' This function converts the time format of columns in a data table.
#'
#' @param dt A data table.
#' @param columns The name of the columns whose time format needs to be converted.
#'
#' @details This function takes a data table \code{dt} and the names of columns \code{columns}
#' as input. It converts the time format for every single column of the specified columns using
#' the following steps:
#' - Parse the column values as POSIXct objects using \code{strptime}.
#' - Format the POSIXct objects to the desired time format using \code{format}.
#' - Update the column values in the data table with the formatted time values.
#'
#' @return This function modifies the input data table \code{dt} by converting the time format
#' of the specified columns.
#'
#' @examples
#' library(data.table)
#' dt <- data.table(
#'   id = 1:3,
#'   time_column = c("08:00:00", "15:30:00", "invalid_time")
#' )
#' convertTimeFormat(dt, "time_column")
#' print(dt)
#'
#' @export
convertTimeFormat <- function(dt, columns) {
  for (column in columns) {
    dt[, (column) := {
      # Convert each value individually while preserving the hms class
      result <- sapply(get(column), function(x) {
        tryCatch(
          hms::as_hms(x),  # Attempt to convert the value to hms
          error = function(e) {
            warning(sprintf("Conversion failed for value '%s': %s", x, e$message))
            NA  # Assign NA for invalid or unparsable values
          }
        )
      })
      # Ensure the column retains the hms class
      data.table::setattr(result, "class", c("hms", "difftime"))
      # Set the units for the hms object as "secs"
      data.table::setattr(result, "units", "secs")
      result
    }]
  }
}

#' Convert Date Format
#'
#' This function converts the date format of columns in a data table.
#'
#' @param dt A data table.
#' @param columns Vector with names of the columns whose date format needs to be converted.
#'
#' @details This function takes a data table \code{dt} and the names of columns \code{columns}
#' as input. It converts the date format for every single column of the specified columns in
#' the following steps:
#' - Convert the column to character type.
#' - Remove time information (if any) from the column values.
#' - Replace '/' with '-' in the column values.
#' - If the values match the pattern YYYY, append '-01-01' to represent the complete date.
#' - If the values match the pattern YYYY-MM, append '-01' to represent the complete date.
#' - Finally, convert the column to date type using \code{lubridate::as_date}.
#'
#' @return This function modifies the input data table \code{dt} by converting the date format
#' of the specified columns.
#'
#' @examples
#' library(data.table)
#' # Single column conversion
#' dt <- data.table(date = c('2020', '2021-05', '2022/12/25', '2023-07-01'))
#' convertDateFormat(dt, 'date')
#'
#' @export
convertDateFormat <- function(dt, columns) {
  for (column in columns) {
    dt[, (column) := as.character(get(column))]
    dt[, (column) := gsub("T.+$", "", get(column))]
    dt[, (column) := gsub("/", "-", get(column))]
    # Set a regular expression pattern for matching YYYY format
    incomplete_date_pattern <- "^[0-9]{4}$"
    years <- grepl(incomplete_date_pattern, dt[[column]])
    dt[years, (column) := paste0(dt[years, get(column)], "-01-01")]

    # Set a regular expression pattern for matching YYYY-MM format
    incomplete_date_pattern <- "^[0-9]{4}-[0-9]{2}$"
    months <- grepl(incomplete_date_pattern, dt[[column]])
    dt[months, (column) := paste0(dt[months, get(column)], "-01")]

    dt[, (column) := lubridate::as_date(get(column))]
  }
}

#' Fix datetime format in specified columns
#'
#' This function fixes the date format in specified columns of a data table.
#'
#' @param dt A data table.
#' @param columns A character vector specifying the columns to fix.
#'
#' @details This function expects a data table \code{dt} and a character vector
#' \code{column} specifying the column to be fixed. It converts the values in
#' the specified column to date-time objects with the format \code{ymd_hms},
#' truncating the time to minutes and setting the timezone to "Europe/Berlin".
#'
#' The function supports various datetime formats, including:
#' - ISO 8601 format with \code{T} separating date and time, e.g., \code{"2020-08-14T02:00:00+03:00"}.
#' - Formats with or without explicit time zones.
#' - UTC timestamps indicated by a trailing \code{"Z"}, e.g., \code{"2011-09-15T06:31:34Z"}.
#'
#' The \code{Z} at the end of a timestamp stands for "Zulu Time", which is equivalent to UTC (Coordinated Universal Time).
#' It indicates that the timestamp is in UTC and does not require additional time zone conversion.
#'
#' @return This function modifies the input data table \code{dt} in place by
#' fixing the date format in the specified column
#'
#' @examples
#' library(data.table)
#' # Converting a datetime column
#' dt <- data.table(id = 1:4, enc_period_end = c("2020-08-14T02:00:00+03:00",
#' "2021-09-10T12:30:00+02:00", "2022-03-15 18:45:00+02:00", "2011-09-15T06:31:34Z"))
#' convertDateTimeFormat(dt, columns = c("enc_period_end"))
#'
#' @export
convertDateTimeFormat <- function(dt, columns) {
  for (column in columns) {
    dt[, (column) := lubridate::ymd_hms(get(column), truncated = 5, tz = GLOBAL_TIMEZONE)]
  }
}

#' Get the beginning of the next day (local time)
#'
#' This function takes a POSIXct timestamp and returns the beginning (00:00:00) of the following day,
#' preserving the original timezone. It uses `as.POSIXctWithTimezone()` to ensure timezone correctness
#' and avoids unintended UTC conversion.
#'
#' @param datetime A `POSIXct` object from which the next day's start should be calculated.
#'
#' @return A `POSIXct` object representing the start of the next day in the same timezone as the input.
#'
#' @examples
#' GLOBAL_TIMEZONE <- "Europe/Berlin"
#' dt <- as.POSIXctWithTimezone("2025-11-10 10:21:59", tz = GLOBAL_TIMEZONE)
#' getStartOfNextDay(dt)
#'
#' @export
getStartOfNextDay <- function(datetime) {
  tz <- attr(datetime, "tzone")
  # Ensure we keep the local time context
  next_day <- as.POSIXlt(datetime, tz = tz)
  next_day$mday <- next_day$mday + 1
  next_day$hour <- 0
  next_day$min <- 0
  next_day$sec <- 0
  as.POSIXct(next_day, tz = tz)
}

#' Safely compute the minimum of a POSIXct vector
#'
#' Computes the minimum value of a `POSIXct` vector while safely handling
#' empty vectors and vectors containing only `NA` values.
#' In such cases, the function returns `NA` instead of `Inf` and suppresses
#' warnings produced by `min(..., na.rm = TRUE)`.
#'
#' @param x A `POSIXct` vector.
#'
#' @return
#' A single `POSIXct` value representing the minimum of `x`,
#' or `NA` if `x` is empty or contains only missing values.
#'
#' @details
#' This helper is intended for use in grouped operations (e.g. with
#' `data.table`) where `min()` may otherwise be called on empty groups.
#'
#' @examples
#' getMinDatetime(as.POSIXct(c("2024-01-01", "2024-01-05")))
#' getMinDatetime(as.POSIXct(c(NA, NA)))
#' getMinDatetime(as.POSIXct(character(0)))
#'
#' @export
getMinDatetime <- function(x) {
  if (length(x) == 0 || all(is.na(x))) {
    as.POSIXct(NA)
  } else {
    min(x, na.rm = TRUE)
  }
}

#' Safely compute the maximum of a POSIXct vector
#'
#' Computes the maximum value of a `POSIXct` vector while safely handling
#' empty vectors and vectors containing only `NA` values.
#' In such cases, the function returns `NA` instead of `-Inf` and suppresses
#' warnings produced by `max(..., na.rm = TRUE)`.
#'
#' @param x A `POSIXct` vector.
#'
#' @return
#' A single `POSIXct` value representing the maximum of `x`,
#' or `NA` if `x` is empty or contains only missing values.
#'
#' @details
#' This helper is intended for use in grouped operations (e.g. with
#' `data.table`) where `max()` may otherwise be called on empty groups.
#'
#' @examples
#' getMaxDatetime(as.POSIXct(c("2024-01-01", "2024-01-05")))
#' getMaxDatetime(as.POSIXct(c(NA, NA)))
#' getMaxDatetime(as.POSIXct(character(0)))
#'
#' @export
getMaxDatetime <- function(x) {
  if (length(x) == 0 || all(is.na(x))) {
    as.POSIXct(NA)
  } else {
    max(x, na.rm = TRUE)
  }
}
