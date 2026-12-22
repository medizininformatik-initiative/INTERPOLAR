"""Build the shareable CSV using fixed identifiers and numeric measurements."""
import bisect
import csv
import io
import re
import sys
import zipfile
import zlib
from datetime import datetime, timezone, timedelta

JOBS = {"cohort-description", "statistical-reports", "mrp-check", "wp8-export", "database-quality-analysis",
        "database-quality-analysis-regular", "database-quality-analysis-broad-consent"}
RESOURCES = r"(condition|observation|patient|encounter|consent|diagnosticreport|procedure|medication|medicationrequest|medicationadministration|medicationstatement|servicerequest|location)"
VALUE_BLOCK = re.compile(r"Value summary " + RESOURCES + r": batch ([1-9][0-9]{0,2})/[0-9]+; (text|suppressed text|numeric|datetime|boolean)")
COUNT_BLOCK = re.compile(r"(Availability counts|Value date ranges) " + RESOURCES + r"; [0-9]+ columns")
CODE_SQL = re.compile(r"Code summary SQL " + RESOURCES + r" \([0-9]+/[0-9]+\); (checking source size|global/local and configured case scopes)", re.IGNORECASE)
COVERAGE = re.compile(r"Code system coverage " + RESOURCES, re.IGNORECASE)
DQA_LINE = re.compile(r"^\[([0-9-]+ [0-9:]+) (UTC|GMT|CET|CEST)\] \[Database Quality Analysis\] (.+): (started\.|finished in ([0-9.]+)s[.;].*)$")


def dqa_intervals(local, job, start, end):
    final = local / "log" / (job + "-console.log")
    pending = local / ".work" / job / "console.log"
    path = final if final.is_file() else pending
    if not path.is_file():
        return
    active = {}
    with path.open(errors="replace") as log:
        for line in log:
            event = DQA_LINE.fullmatch(line.rstrip())
            if not event:
                continue
            stamp, zone, raw, _, duration = event.groups()
            block = VALUE_BLOCK.fullmatch(raw)
            count = COUNT_BLOCK.fullmatch(raw)
            code_sql = CODE_SQL.fullmatch(raw)
            coverage = COVERAGE.fullmatch(raw)
            if block:
                resource, index, kind = block.groups()
                step = f"{resource}-{kind.replace(' ', '-')}-block-{int(index)}"
            elif count:
                kind, resource = count.groups()
                step = resource + ("-availability" if kind == "Availability counts" else "-date-range")
            elif code_sql:
                resource, kind = code_sql.groups()
                step = resource.lower() + ("-code-source-size" if kind == "checking source size" else "-code-summary")
            elif coverage:
                step = coverage.group(1).lower() + "-code-coverage"
            else:
                continue
            offset = {"UTC": 0, "GMT": 0, "CET": 1, "CEST": 2}[zone]
            wall = datetime.fromisoformat(stamp).replace(tzinfo=timezone(timedelta(hours=offset))).timestamp()
            if duration is None:
                active[step] = wall
            elif step in active:
                elapsed = float(duration)
                # Reconcile the two whole-second timestamps with the worker's duration.
                logged = active.pop(step)
                earliest = max(logged, wall - elapsed)
                latest = min(logged + 1, wall + 1 - elapsed)
                midpoint = (earliest + latest) / 2
                left, right = max(start, midpoint), min(end, midpoint + elapsed)
                if left <= right:
                    yield job, step, left, right, float(duration)


def intervals(run, starts, end, status):
    jobs = [(job, left, right) for (job, left), right in zip(starts, [s for _, s in starts[1:]] + [end])]
    for job, left, right in jobs:
        yield job, "total", left, right, right - left
        if job.startswith("database-quality-analysis"):
            try:
                yield from dqa_intervals(run / "analyse/local/dataprocessor", job, left, right)
            except OSError:
                if status != -1:
                    raise
    # During interruption ZIPs may still be open or only partially copied.
    if status == -1:
        return
    # The batch already publishes validated prepare/analysis/render timings.
    for archive in (run / "analyse/global/dataprocessor").glob("*.zip"):
        # A killed worker can leave an unpublished copy in the output directory.
        if archive.name.startswith(".batch-"):
            continue
        try:
            # Only use timings from a completely readable summary.
            timings = list(archive_intervals(archive, jobs))
        except (zipfile.BadZipFile, zlib.error, EOFError, OSError, ValueError, csv.Error):
            if status == 0:
                raise
            print("WARNUNG: ZIP oder Laufübersicht nicht lesbar. Die Phasenzeiten dieses Archivs fehlen.", file=sys.stderr)
            continue
        yield from timings


def archive_intervals(archive, jobs):
    with zipfile.ZipFile(archive) as z:
        for name in z.namelist():
            if name.split("/")[-1] != "run_summary.csv":
                continue
            with z.open(name) as raw:
                for row in csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8-sig")):
                    step = row.get("phase")
                    if row.get("record_type") != "step" or step not in {"prepare", "analysis", "render"}:
                        continue
                    left = datetime.fromisoformat(row.get("started_at") or "").timestamp()
                    right = datetime.fromisoformat(row.get("finished_at") or "").timestamp()
                    for job, a, b in jobs:
                        if a <= (left + right) / 2 <= b:
                            yield job, step, left, right, right - left
                            break


def write_report(run, begin, end, starts, status):
    with (run / "messreihe.csv").open() as stream:
        samples = [{k: float(v) for k, v in row.items()} for row in csv.DictReader(stream)]
    times = [begin + r["seconds"] for r in samples]
    base = samples[0]
    filesystems = [k for k in base if k.endswith("_free")]
    temp = ("pg_temp", "batch_work", "r_temp")
    fields = ["job", "step", "batch_exit", "duration_s", "peak_at_s", "temp_mib", *[k + "_mib" for k in temp],
              "outputs_mib", "database_change_mib", "wal_change_mib", *[k + "_change_mib" for k in filesystems],
              "pg_temp_written_mib", "pg_ram_peak_mib", "r_ram_peak_mib"]

    def mib(value):
        return round(value / 2**20, 3)

    def report(job, step, duration, rows, peak):
        data = dict(job=job, step=step, batch_exit=status, duration_s=round(duration, 3))
        if not rows:
            return data
        data.update(peak_at_s=peak["seconds"], temp_mib=mib(sum(peak[k] for k in temp)),
                    database_change_mib=mib(peak["pg_database"] - base["pg_database"]),
                    wal_change_mib=mib(peak["pg_wal"] - base["pg_wal"]),
                    pg_ram_peak_mib=mib(max(r["pg_ram"] for r in rows)),
                    r_ram_peak_mib=mib(max(r["r_ram"] for r in rows)))
        for k in (*temp, "outputs"):
            data[k + "_mib"] = mib(peak[k])
        for k in filesystems:
            data[k + "_change_mib"] = mib(peak[k] - base[k])
        return data

    result = []
    spans = [("batch", "total", begin, end, end - begin), *intervals(run, starts, end, status)]
    for job, step, left, right, duration in spans:
        i = bisect.bisect_left(times, left)
        j = bisect.bisect_right(times, right)
        rows = samples[i:j]
        peak = max(rows, key=lambda r: sum(r[k] for k in temp), default=None)
        entry = report(job, step, duration, rows, peak)
        if rows:
            counter_end = samples[-1] if job == "batch" else rows[-1]
            entry["pg_temp_written_mib"] = mib(counter_end["pg_temp_written"] - samples[max(i-1, 0)]["pg_temp_written"])
        result.append(entry)
    # A WAL spike or persistent output can exhaust a mount outside the temp peak.
    for fs in filesystems:
        peak = min(samples, key=lambda r: r[fs])
        stamp = begin + peak["seconds"]
        job = next((name for name, step, a, b, _ in spans[1:] if step == "total" and a <= stamp <= b), "batch")
        result.append(report(job, fs + "_minimum", 0, [peak], peak))
    with (run / ".bericht.tmp").open("x", newline="") as stream:
        writer = csv.DictWriter(stream, fields)
        writer.writeheader()
        writer.writerows(result)
    (run / ".bericht.tmp").rename(run / "batch-messbericht.csv")
