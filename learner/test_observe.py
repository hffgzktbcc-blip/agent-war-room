import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class ObserveTests(unittest.TestCase):
    def run_observe(self, stored, log):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            script = root / "observe.py"
            shutil.copyfile(Path(__file__).with_name("observe.py"), script)
            data = root / "data"
            data.mkdir()
            store = data / "lessons.jsonl"
            store.write_text(stored)
            log_path = root / "warroom.log"
            log_path.write_text(log)
            result = subprocess.run(
                [sys.executable, str(script)],
                env={**os.environ, "WARROOM_LOG": str(log_path)},
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout, (data / "PLAYBOOK.md").read_text(), store.read_text()

    def test_skips_bad_rows_and_preserves_good_and_new_lessons(self):
        good = json.dumps({
            "id": "cba06b5736fa", "family": "signals", "lesson": "old",
        })
        broken = '\n'.join([
            good, 'not json', 'null', '[]', '{}',
            '{"id":"x","family":[],"lesson":"bad"}', '{"id":"truncated"',
        ])
        out, playbook, updated = self.run_observe(
            broken, "[10:00] Example: LESSON: [signals] old\n"
            "[10:01] Example: LESSON: [signals] new\n",
        )
        self.assertEqual(out.strip(), "1 new lesson(s), 2 total, 1 topic(s)")
        self.assertIn("## signals (2 lessons)\n- old\n- new\n", playbook)
        self.assertTrue(updated.startswith(broken + "\n"))
        self.assertEqual(json.loads(updated.splitlines()[-1])["lesson"], "new")

    def test_clean_summary_is_unchanged(self):
        out, playbook, _ = self.run_observe(
            "", "[10:00] Example: LESSON: [signals] new\n",
        )
        self.assertEqual(out, "1 new lesson(s), 1 total, 1 topic(s)\n")
        self.assertIn("- new\n", playbook)


if __name__ == "__main__":
    unittest.main()
