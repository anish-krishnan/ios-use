"""Exercise the Mac switch protocol without connecting to a phone."""
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import Mock
import uuid

Helper = runpy.run_path(str(Path(__file__).with_name("demo-location.py")))["Helper"]


def request(enabled, created=100):
    return dict(enabled=enabled, created=created, id=str(uuid.uuid4()).upper())


class DemoTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.helper = Helper("test", self.directory, self.directory)
        self.helper.run = Mock(return_value=True)

    def test_expiry_and_reconnect_do_not_replay(self):
        start = request(True)
        for now in (101, 102, 600, 702, 800):
            self.helper.update(start, now)
        self.assertEqual(self.helper.run.call_count, 2)
        self.helper.run.assert_called_with("simulate location clear")
        self.assertEqual(self.helper.state["status"], "off")
        restarted = Helper("test", self.directory, self.directory)
        restarted.run = Mock()
        restarted.update(start, 801)
        restarted.run.assert_not_called()

    def test_stale_enable_is_discarded(self):
        for created in (70, 110):
            self.helper.update(request(True, created), 100)
        self.helper.run.assert_not_called()
        self.assertEqual(self.helper.state["status"], "failed")

    def test_off_and_interrupted_clear(self):
        self.helper.update(request(True), 101)
        stop = request(False)
        self.helper.run.side_effect = [False, True]
        self.helper.update(stop, 102)
        self.assertEqual(self.helper.state["status"], "clearing")
        self.helper.update(None, 103)
        self.assertEqual(self.helper.state, dict(id=stop["id"], status="off", until=0))

    def test_uncertain_start_clears_before_reporting_failure(self):
        self.helper.run.side_effect = [False, True]
        self.helper.update(request(True), 101)
        self.helper.run.assert_called_with("simulate location clear")
        self.assertEqual(self.helper.state["status"], "failed")


if __name__ == "__main__":
    unittest.main()
