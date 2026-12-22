import csv
import io
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import patch

from measure_batch import watch_jobs
from report import write_report


class BatchMeasurementTest(unittest.TestCase):
    def test_report_contains_only_technical_labels_and_simultaneous_peaks(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            log = run / "analyse/local/dataprocessor/log"
            log.mkdir(parents=True)
            job = "database-quality-analysis-regular"
            prefix = "[Database Quality Analysis] Value summary "
            with (log / (job + "-console.log")).open("w") as stream:
                for resource in ("condition", "private-site-value"):
                    for second, event in [(0, "started."), (2, "finished in 2.00s; 123456 aggregate rows.")]:
                        stream.write(f"[2026-01-01 00:00:0{second} UTC] {prefix}{resource}: batch 1/2; text: {event}\n")
            mib = 2**20
            keys = ("seconds", "pg_temp", "pg_ram", "pg_temp_written", "pg_database", "pg_wal",
                    "pg_fs_1_free", "batch_work", "r_temp", "outputs", "r_ram", "output_fs_free")
            with (run / "messreihe.csv").open("w") as stream:
                writer = csv.writer(stream)
                writer.writerow(keys)
                for sec, pg, staging, free in [(0, 0, 0, 200), (1, 50, 5, 145), (2, 0, 40, 100)]:
                    writer.writerow([sec, pg*mib, mib, sec*mib, mib, mib, free*mib, staging*mib, 0, 0, mib, free*mib])
            begin = datetime(2026, 1, 1, tzinfo=timezone.utc).timestamp()
            write_report(run, begin, begin + 2, [(job, begin)], 0)
            report = run / "batch-messbericht.csv"
            with report.open() as stream:
                rows = {r["step"]: r for r in csv.DictReader(stream)}
            self.assertEqual(float(rows["condition-text-block-1"]["temp_mib"]), 55)
            self.assertEqual(float(rows["pg_fs_1_free_minimum"]["peak_at_s"]), 2)
            self.assertNotIn("private-site-value", report.read_text())
            self.assertNotIn("123456", report.read_text())

    def write_samples(self, run):
        (run / "messreihe.csv").write_text(
            "seconds,pg_temp,pg_ram,pg_temp_written,pg_database,pg_wal,batch_work,r_temp,outputs,r_ram\n"
            "0,0,0,0,0,0,0,0,0,0\n"
            "1,1048576,0,0,0,0,0,0,0,0\n"
            "2,0,0,0,0,0,0,0,0,0\n"
        )

    def test_wp8_has_its_own_duration_and_peak(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            self.write_samples(run)
            starts = []
            pipe = io.StringIO(
                "Data Processor batch: cohort-description\n"
                "Data Processor batch: wp8-export\n"
                "Data Processor batch: wp8-export failed (test).\n"
                "Data Processor batch: mrp-check\n"
            )
            with patch("measure_batch.time.time", side_effect=[0, 0.5, 1.5]):
                watch_jobs(pipe, run / "batch.log", starts)
            write_report(run, 0, 2, starts, 1)
            with (run / "batch-messbericht.csv").open() as stream:
                rows = list(csv.DictReader(stream))[1:]
            self.assertEqual([r["job"] for r in rows], ["cohort-description", "wp8-export", "mrp-check"])
            self.assertEqual([float(r["duration_s"]) for r in rows], [0.5, 1, 0.5])
            self.assertEqual([float(r["temp_mib"]) for r in rows], [0, 1, 0])

    def test_failed_worker_preserves_valid_timings_and_exit_code(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            self.write_samples(run)
            archives = run / "analyse/global/dataprocessor"
            archives.mkdir(parents=True)
            (archives / ".batch-incomplete.zip").write_bytes(b"PK")
            (archives / "broken.zip").write_bytes(b"PK")
            summary = ("record_type,phase,started_at,finished_at\n"
                       "step,analysis,1970-01-01T00:00:00+00:00,1970-01-01T00:00:01+00:00\n")
            with zipfile.ZipFile(archives / "complete.zip", "w") as archive:
                archive.writestr("run_summary.csv", summary)
            with zipfile.ZipFile(archives / "truncated.zip", "w") as archive:
                archive.writestr("run_summary.csv", summary + "step,render,1970-01-01T00:00:01+00:00")
            warnings = io.StringIO()
            with redirect_stderr(warnings):
                write_report(run, 0, 2, [("cohort-description", 0)], 137)
            self.assertEqual(warnings.getvalue().count("WARNUNG"), 2)
            with (run / "batch-messbericht.csv").open() as stream:
                rows = list(csv.DictReader(stream))
            self.assertEqual([r["step"] for r in rows], ["total", "total", "analysis"])
            self.assertTrue(all(r["batch_exit"] == "137" for r in rows))
            self.assertEqual(float(rows[0]["temp_mib"]), 1)

    def test_successful_batch_still_checks_published_archives(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            self.write_samples(run)
            archives = run / "analyse/global/dataprocessor"
            archives.mkdir(parents=True)
            (archives / "broken.zip").write_bytes(b"PK")
            with self.assertRaises(zipfile.BadZipFile):
                write_report(run, 0, 2, [], 0)

    def test_interruption_preserves_samples_despite_unfinished_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            archive_dir = run / "analyse/global/dataprocessor"
            archive_dir.mkdir(parents=True)
            (archive_dir / "unfinished.zip").write_bytes(b"PK")
            self.write_samples(run)
            write_report(run, 0, 2, [("cohort-description", 0.5)], -1)
            with (run / "batch-messbericht.csv").open() as stream:
                rows = list(csv.DictReader(stream))
            self.assertEqual([r["job"] for r in rows], ["batch", "cohort-description"])
            self.assertTrue(all(r["batch_exit"] == "-1" for r in rows))
            self.assertEqual(float(rows[1]["temp_mib"]), 1)
