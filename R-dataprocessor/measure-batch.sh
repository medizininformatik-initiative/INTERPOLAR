#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
if ! command -v python3 >/dev/null 2>&1; then
    echo "WARNUNG: Python 3 fehlt. Bitte Python 3 auf dem Docker-Rechner installieren und den Messlauf erneut starten." >&2
    exit 1
fi
exec python3 -B R-dataprocessor/measurement/measure_batch.py "$@"
