import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location("runner_fallback", pathlib.Path(__file__).resolve().parents[1] / ".github/scripts/runner_fallback.py")
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)

REPO = "owner/repo"
SHA = "a" * 40
EVENT = dict(id=123, run_attempt=1, head_sha=SHA, head_branch="main",
             event="workflow_dispatch", path=".github/workflows/build.yml",
             head_repository={"full_name": REPO}, display_title="Build iOS IPA | auto | publish=true",
             status="queued")
JOB = dict(name="build", status="queued", labels=["macos-15"], runner_name=None, steps=[])


class Simulation:
    def __init__(self, event=None):
        self.event = EVENT.copy() if event is None else event
        self.run = self.event.copy()
        self.job = JOB.copy()
        self.sha = SHA
        self.commands = []
        self.now = 0
        self.cancel_result = "cancelled"
        self.job_reads = 0
        self.assign_on_recheck = False

    def fetch(self, path):
        if "/git/ref/" in path:
            return {"object": {"sha": self.sha}}
        if "/jobs?" in path:
            self.job_reads += 1
            if self.assign_on_recheck and self.job_reads == 2:
                self.job["runner_name"] = "runner"
            return {"jobs": [self.job.copy()]}
        return self.run.copy()

    def command(self, *args):
        self.commands.append(args)
        if args[0] == "api" and self.cancel_result is not None:
            self.run.update(status="completed", conclusion=self.cancel_result)
        return "OK"

    def sleep(self, seconds):
        self.now += seconds

    def execute(self, age=lambda _: 180):
        return policy.switch(self.event, REPO, self.fetch, self.command,
                             self.sleep, lambda: self.now, age)


class RunnerFallbackTests(unittest.TestCase):
    def test_switch_preserves_publish_and_commit(self):
        s = Simulation()
        self.assertTrue(s.execute())
        self.assertEqual(len(s.commands), 2)
        self.assertEqual(s.commands[0], ("api", "-X", "POST", "repos/owner/repo/actions/runs/123/cancel"))
        self.assertEqual(s.commands[1], ("workflow", "run", "build.yml", "--ref", "main", "-f",
                                          "runner=macos-15-intel", "-f", "publish=true", "-f", "expected_sha=" + SHA))

    def test_nonpublishing_branch_preserved(self):
        s = Simulation(dict(EVENT, head_branch="feature/test", display_title="Build iOS IPA | auto | publish=false"))
        self.assertTrue(s.execute())
        self.assertIn("feature/test", s.commands[1])
        self.assertIn("publish=false", s.commands[1])

    def test_waits_for_threshold(self):
        s = Simulation()
        self.assertTrue(s.execute(lambda _: s.now))
        self.assertEqual(s.now, 180)

    def test_manual_intel_and_external_repo_ignored(self):
        for event in (dict(EVENT, display_title="Build iOS IPA | macos-15-intel | publish=true"),
                      dict(EVENT, head_repository={"full_name": "other/repo"})):
            s = Simulation(event)
            self.assertFalse(s.execute())
            self.assertFalse(s.commands)

    def test_assigned_or_running_is_never_cancelled(self):
        for change in ({"runner_name": "runner"}, {"status": "in_progress"},
                       {"steps": [{"name": "checkout"}]}, {"labels": ["macos-15-intel"]}):
            s = Simulation()
            s.job.update(change)
            self.assertFalse(s.execute())
            self.assertFalse(s.commands)

    def test_runner_assigned_during_recheck(self):
        s = Simulation()
        s.assign_on_recheck = True
        self.assertFalse(s.execute())
        self.assertFalse(s.commands)

    def test_branch_moved(self):
        s = Simulation()
        s.sha = "b" * 40
        self.assertFalse(s.execute())
        self.assertFalse(s.commands)

    def test_no_duplicate_if_cancellation_unconfirmed(self):
        s = Simulation()
        s.cancel_result = None
        with self.assertRaises(RuntimeError):
            s.execute()
        self.assertEqual(len(s.commands), 1)

    def test_original_completed_successfully_no_fallback(self):
        s = Simulation()
        s.cancel_result = "success"
        self.assertFalse(s.execute())
        self.assertEqual(len(s.commands), 1)

    def test_rerun_not_cancelled(self):
        s = Simulation()
        s.run["run_attempt"] = 2
        self.assertFalse(s.execute())
        self.assertFalse(s.commands)


if __name__ == "__main__":
    unittest.main()
