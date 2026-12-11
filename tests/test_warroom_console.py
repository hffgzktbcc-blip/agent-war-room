import importlib.util
import os
from pathlib import Path
import unittest
from unittest.mock import patch


class Screen:
    def __init__(self, keys):
        self.keys = iter(keys)
        self.writes = []

    def __getattr__(self, name):
        return lambda *args: None

    def getmaxyx(self):
        return 24, 100

    def getch(self):
        return next(self.keys)

    def addnstr(self, row, column, text, *args):
        self.writes.append((row, text))


class ConsoleTests(unittest.TestCase):
    def setUp(self):
        script = (Path(__file__).resolve().parents[1] / "warroom" / "warroom-console.py")
        spec = importlib.util.spec_from_file_location("warroom_console", script)
        self.console = importlib.util.module_from_spec(spec)
        # Do not source the project's config or use a real terminal or log.
        with patch.dict(os.environ, {"WARROOM_LOG": "/not-a-real-warroom-log"}):
            with patch("subprocess.run", return_value=type("Result", (), {"stdout": ""})()):
                spec.loader.exec_module(self.console)

    def exercise(self, post_result, keys):
        screen = Screen(keys)
        results = iter(post_result)

        def run(args, *, check):
            result = next(results)
            if isinstance(result, self.console.subprocess.CalledProcessError):
                if check:
                    raise result
                return self.console.subprocess.CompletedProcess(args, result.returncode)
            if isinstance(result, OSError):
                raise result
            return self.console.subprocess.CompletedProcess(args, 0)

        with patch.object(self.console, "curses") as curses, \
                patch.object(self.console.select, "select", return_value=([0], [], [])), \
                patch.object(self.console.subprocess, "run", side_effect=run) as post:
            curses.A_BOLD = curses.A_DIM = 0
            curses.color_pair.return_value = 0
            self.console.main(screen)
        return screen.writes, [call.args[0][-1] for call in post.call_args_list]

    def test_bad_exit_keeps_draft_for_retry(self):
        error = self.console.subprocess.CalledProcessError(1, ["post.sh"])
        output, sent = self.exercise([error, None], [*map(ord, "draft"), 10, ord("!"), 10, 4])
        self.assertEqual(sent, ["draft", "draft!"])
        self.assertIn((22, "Could not post (is warroom/post.sh working?)"), output)
        self.assertTrue(any(row == 22 and text.startswith("Posted at ") for row, text in output))
        self.assertEqual([text for row, text in output if row == 23][-1], "")

    def test_missing_helper_does_not_exit(self):
        output, sent = self.exercise(
            [FileNotFoundError("helper")], [*map(ord, "draft"), 10, 4],
        )
        self.assertEqual(sent, ["draft"])
        self.assertIn((22, "Could not post (is warroom/post.sh working?)"), output)
        self.assertEqual([text for row, text in output if row == 23][-1], "draft")


if __name__ == "__main__":
    unittest.main()
