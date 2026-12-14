import csv
import tempfile
import unittest
from datetime import datetime, timezone
from pathlib import Path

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

    def test_interruption_preserves_samples_despite_unfinished_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            run = Path(directory)
            archive_dir = run / "analyse/global/dataprocessor"
            archive_dir.mkdir(parents=True)
            (archive_dir / "unfinished.zip").write_bytes(b"PK")
            (run / "messreihe.csv").write_text(
                "seconds,pg_temp,pg_ram,pg_temp_written,pg_database,pg_wal,batch_work,r_temp,outputs,r_ram\n"
                "0,0,0,0,0,0,0,0,0,0\n"
                "1,1048576,0,0,0,0,0,0,0,0\n"
            )
            write_report(run, 0, 2, [("cohort-description", 0.5)], -1)
            with (run / "batch-messbericht.csv").open() as stream:
                rows = list(csv.DictReader(stream))
            self.assertEqual([r["job"] for r in rows], ["batch", "cohort-description"])
            self.assertTrue(all(r["batch_exit"] == "-1" for r in rows))
            self.assertEqual(float(rows[1]["temp_mib"]), 1)
