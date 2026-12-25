import csv
import io
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


class ReportCSVTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.source = Path(self.directory.name) / "activity.csv"
        self.tag = 'Research, "draft"\nnext'
        self.apps = ['Editor, One', 'Browser "two"\nnext']
        with self.source.open("w", encoding="utf-8", newline="") as handle:
            writer = csv.writer(handle)
            writer.writerow(["start_time", "end_time", "duration", "is_idle", "effective_tag_name", "app_name"])
            for index, app in enumerate(self.apps):
                start = 1700000000 + index * 900
                writer.writerow([start, start + 900, 900, 0, self.tag, app])

    def report(self, name):
        result = subprocess.run(
            [sys.executable, str(Path(__file__).with_name(name)), "--csv", str(self.source)],
            check=True, capture_output=True, text=True,
        )
        rows = list(csv.DictReader(io.StringIO(result.stdout)))
        self.assertEqual(len(rows), 1)
        self.assertNotIn(None, rows[0], "CSV fields must retain their column boundaries")
        return rows[0]

    def test_tag_names_round_trip_csv_special_characters(self):
        row = self.report("tag_time_report.py")
        self.assertEqual(row["tag"], self.tag)
        self.assertEqual(row["sessions"], "2")
        self.assertEqual(row["active_hours"], "0.50")
        self.assertEqual(row["share_percent"], "100.0")

    def test_transition_names_round_trip_csv_special_characters(self):
        row = self.report("switch_transition_report.py")
        self.assertEqual([row["from_app"], row["to_app"]], self.apps)
        self.assertEqual(row["switch_count"], "1")

    def test_focus_names_round_trip_csv_special_characters(self):
        row = self.report("focus_block_report.py")
        self.assertEqual(row["tag"], self.tag)
        self.assertEqual(row["apps"], "|".join(sorted(self.apps)))
        self.assertEqual(row["duration_minutes"], "30.0")
        self.assertEqual(row["app_count"], "2")


if __name__ == "__main__":
    unittest.main()
