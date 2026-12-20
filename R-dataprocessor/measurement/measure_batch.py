"""Measure the standard analysis batch on the local Compose host."""
import csv
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from datetime import datetime
from pathlib import Path

from report import JOBS, write_report

HERE = Path(__file__).resolve().parent
PG = (HERE / "postgres.sh").read_text()
WORKER = (HERE / "worker.sh").read_text()
DOCKER_HELP = "Docker starten und das Skript mit einem für diesen Docker-Daemon berechtigten Konto ausführen."
PG_HELP = ("Im cds_hub-Container Lesezugriff auf PGDATA, Tablespaces, WAL und cgroup v2 sowie "
           "eine lokale psql-Anmeldung mit Zugriff auf pg_stat_database, pg_database_size und pg_ls_waldir ermöglichen.")
R_HELP = "Dem R-Container Lesezugriff auf cgroup v2 und Schreib- und Leserechte in den drei lokalen Laufordnern geben."
NETWORK_HELP = "Den Standortbetrieb bitten, das Anlegen eines internen Docker-Netzes und die Verbindung zu cds_hub zu ermöglichen."


class CheckError(Exception):
    pass


SAMPLE_ERRORS = {
    41: "RAM-Messung gesperrt. Der Standortbetrieb muss memory.stat der cgroup v2 im Messcontainer lesbar machen.",
    42: "PostgreSQL-Statistiken nicht lesbar. Lokale psql-Anmeldung im cds_hub-Container prüfen und dem Messkonto Zugriff auf pg_stat_database, pg_database_size und pg_ls_waldir geben.",
    43: "PostgreSQL-Temporärdateien nicht lesbar. Der Standortbetrieb muss dem Docker-Messprozess Lese- und Verzeichniszugriff auf PGDATA/base und alle PostgreSQL-Tablespaces geben.",
    44: "Freier PostgreSQL-Platz nicht messbar. Tablespace- und WAL-Mounts auf dem Datenbankrechner prüfen und für stat und df zugänglich machen.",
    45: "Dateigrößen nach vier Versuchen nicht messbar. Bitte Docker-Dateifreigabe und Leserechte für die Ordner local, global und tmp unter analyse/ prüfen.",
}


def command(args, remedy, exit_messages=None):
    try:
        return subprocess.check_output(args, stderr=subprocess.DEVNULL, text=True, timeout=90).strip()
    except subprocess.CalledProcessError as error:
        raise CheckError((exit_messages or {}).get(error.returncode, remedy)) from error
    except (OSError, subprocess.TimeoutExpired) as error:
        raise CheckError(remedy) from error


def cleanup(*args):
    try:
        command(["docker", *args], "Temporäre Docker-Ressource manuell bereinigen: docker " + " ".join(args))
    except CheckError as error:
        print("WARNUNG:", error, file=sys.stderr)


def setup(stack, run, worker):
    db = command(["docker", "compose", "ps", "-q", "cds_hub"], DOCKER_HELP)
    if not db:
        raise CheckError("Die lokale PostgreSQL-Kopie mit docker compose up -d cds_hub starten.")
    net = worker + "-net"
    command(["docker", "network", "create", "--internal", net], NETWORK_HELP)
    stack.callback(cleanup, "network", "rm", net)
    command(["docker", "network", "connect", "--alias", "cds_hub", net, db], NETWORK_HELP)
    stack.callback(cleanup, "network", "disconnect", net, db)
    args = ["docker", "compose", "run", "-d", "--no-deps", "--pull", "never", "--name", worker,
            "--entrypoint", "sleep", "-e", "TMPDIR=/batch-tmp"]
    mounts = {}
    for folder, dest in [("local", "/src/outputLocal"), ("global", "/src/outputGlobal"), ("tmp", "/batch-tmp")]:
        path = run / "analyse" / folder
        path.mkdir(parents=True)
        args.extend(["-v", f"{path}:{dest}"])
        mounts[dest] = path
    command(args + ["r-env", "infinity"], "Das passende lokale R-Image mit docker compose build r-env vorbereiten und die Compose-Mounts prüfen.")
    stack.callback(cleanup, "rm", "-f", worker)

    # No batch code runs until the only connected network is internal and the
    # output mounts point into this private measurement directory.
    def inspect():
        return json.loads(command(["docker", "inspect", worker], DOCKER_HELP))[0]
    state = inspect()
    for network in state["NetworkSettings"]["Networks"]:
        command(["docker", "network", "disconnect", network, worker], NETWORK_HELP)
    command(["docker", "network", "connect", net, worker], NETWORK_HELP)
    state = inspect()
    if set(state["NetworkSettings"]["Networks"]) != {net}:
        raise CheckError(NETWORK_HELP)
    actual = {m["Destination"]: m for m in state["Mounts"]}
    for dest, path in mounts.items():
        mount = actual.get(dest, {})
        if (mount.get("Type") != "bind" or not mount.get("RW") or Path(mount["Source"]).resolve() != path
                or any(target.startswith(dest + "/") for target in actual)):
            raise CheckError("Die Compose-Ausgabemounts prüfen. Beide Ausgaben und R-Temp müssen vollständig im lokalen Messordner liegen; zusätzliche Mounts darunter entfernen.")
    command(["docker", "exec", worker, "bash", "-ec",
             'for d in /src/outputLocal /src/outputGlobal "$TMPDIR"; do f=$(mktemp "$d/.probe.XXXXXX"); rm "$f"; done'], R_HELP)
    command(["docker", "exec", worker, "bash", "-ec",
             'Rscript -e \'s <- socketConnection("cds_hub", 5432, timeout=5); close(s)\''],
            "PostgreSQL ist im Messnetz nicht erreichbar. Prüfen, ob cds_hub im Container auf TCP-Port 5432 lauscht.")
    return db


def values(container, script, remedy):
    result = command(["docker", "exec", container, "bash", "-euo", "pipefail", "-c", script], remedy, SAMPLE_ERRORS)
    try:
        return [int(value) for value in result.split()]
    except ValueError as error:
        raise CheckError(remedy) from error


def sample(pool, db, worker, run):
    pg = pool.submit(values, db, PG, PG_HELP)
    r = pool.submit(values, worker, WORKER, R_HELP)
    pg_values = pg.result()
    r_values = r.result()
    if len(pg_values) < 6 or len(r_values) != 4:
        raise CheckError("Messwerte unvollständig. " + PG_HELP + " " + R_HELP)
    keys = ["pg_temp", "pg_ram", "pg_temp_written", "pg_database", "pg_wal"]
    keys.extend(f"pg_fs_{i}_free" for i in range(1, len(pg_values) - 4))
    result = dict(zip(keys, pg_values))
    result.update(zip(("batch_work", "r_temp", "outputs", "r_ram"), r_values))
    result["output_fs_free"] = shutil.disk_usage(run).free
    return result


def watch_jobs(pipe, log, starts):
    with pipe, log.open("w") as stream:
        for line in pipe:
            stream.write(line)
            stream.flush()
            label = line.strip()[len("Data Processor batch: "):]
            if line.startswith("Data Processor batch: ") and label in JOBS:
                starts.append((label, time.time()))


def measure(run, db, worker, pool):
    baseline = sample(pool, db, worker, run)
    starts = []
    with (run / "messreihe.csv").open("x", newline="") as stream:
        writer = csv.DictWriter(stream, ["seconds", *baseline])
        writer.writeheader()
        begin = time.time()
        def record(now, measurement):
            if measurement.keys() != baseline.keys():
                raise CheckError("Die Dateisysteme haben sich geändert. Mit unveränderten Tablespaces erneut messen.")
            writer.writerow(dict(seconds=round(now - begin, 3), **measurement))
            stream.flush()

        record(begin, baseline)
        proc = subprocess.Popen(["docker", "exec", worker, "Rscript", "R-dataprocessor/StartDataProcessor.R", "batch"],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
        watcher = threading.Thread(target=watch_jobs, args=(proc.stdout, run / "analyse/batch.log", starts), daemon=True)
        watcher.start()
        print("Messung läuft.", flush=True)
        try:
            while proc.poll() is None:
                tick = time.monotonic()
                now = time.time()
                record(now, sample(pool, db, worker, run))
                try:
                    proc.wait(timeout=max(0, 0.5 - (time.monotonic() - tick)))
                except subprocess.TimeoutExpired:
                    pass
            end = time.time()
            watcher.join()
            # PostgreSQL may publish the last backend's cumulative stats late.
            time.sleep(1)
            record(time.time(), sample(pool, db, worker, run))
        except (CheckError, OSError, KeyboardInterrupt):
            end = time.time()
            if proc.poll() is None:
                proc.terminate()
                proc.wait()
            watcher.join(timeout=2)
            # Every complete sample has already been flushed. On Windows close
            # the writer before reopening the time series for the partial report.
            stream.close()
            try:
                write_report(run, begin, end, list(starts), -1)
                print("Teilbericht bis zum Abbruch:", run / "batch-messbericht.csv", flush=True)
            except (OSError, ValueError, csv.Error, KeyError) as error:
                print("Teilbericht konnte nicht gespeichert werden. Messreihe lokal prüfen.",
                      type(error).__name__, file=sys.stderr)
            raise
    write_report(run, begin, end, starts, proc.returncode)
    if proc.returncode:
        raise CheckError("Batch fehlgeschlagen. Lokale Logs unter analyse/ prüfen; der Bericht ist als unvollständig markiert.")


def main():
    if len(sys.argv) != 1:
        raise CheckError("Den Messlauf ohne Parameter mit ./R-dataprocessor/measure-batch.sh starten.")
    os.umask(0o077)
    directory = Path("outputLocal/dataprocessor/batch-messung").resolve()
    global_dir = Path("outputGlobal").resolve()
    if directory == global_dir or global_dir in directory.parents:
        raise CheckError("Der lokale Messordner liegt im Ausleitungsverzeichnis. Standortbetrieb: outputLocal auf ein getrenntes lokales Verzeichnis legen.")
    directory.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix=datetime.now().strftime("%Y%m%d-%H%M%S-"), dir=directory))
    print("Lokaler Messordner:", run, flush=True)
    with ExitStack() as stack, ThreadPoolExecutor(2) as pool:
        worker = "ip-measure-" + uuid.uuid4().hex[:12]
        db = setup(stack, run, worker)
        measure(run, db, worker, pool)
    print("Zur manuellen Freigabe:", run / "batch-messbericht.csv")


if __name__ == "__main__":
    def interrupt(*_):
        raise KeyboardInterrupt
    signal.signal(signal.SIGTERM, interrupt)
    try:
        main()
    except CheckError as error:
        sys.exit(f"WARNUNG: {error} Danach ./R-dataprocessor/measure-batch.sh erneut starten.")
    except OSError as error:
        sys.exit(f"WARNUNG: Lokale Datei nicht zugänglich ({error.filename}). Freien Platz und Zugriffsrechte im Messordner prüfen.")
    except KeyboardInterrupt:
        sys.exit("Messung unterbrochen. Die bisherige Messreihe bleibt im lokalen Messordner.")
