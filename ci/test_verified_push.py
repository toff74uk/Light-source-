import datetime as dt
import unittest

from verified_push import verified_run


class PushTests(unittest.TestCase):
    def setUp(self):
        self.now = dt.datetime(2026, 12, 21, 12, tzinfo=dt.timezone.utc)
        self.run = dict(id=42, created_at="2026-12-21T10:00:00Z", event="push", head_sha="abc",
                        path=".github/workflows/ios.yml", repository={"id": 8}, head_repository={"id": 8},
                        head_branch="feature/test", conclusion="success")
        self.jobs = [dict(name=name, conclusion="success") for name in ["Compile check"]]

    def lookup(self, endpoint):
        if endpoint.startswith("workflows/ios.yml/runs?"):
            self.assertIn("branch=feature%2Ftest", endpoint)
            self.assertIn("head_sha=abc", endpoint)
            return {"workflow_runs": [self.run]}
        if endpoint == "runs/42/jobs?per_page=100":
            return {"jobs": self.jobs}
        self.fail(endpoint)

    def check(self):
        return verified_run("feature/test", "abc", 8, self.now, self.lookup)

    def test_recent_verified_push(self):
        self.assertEqual(self.check(), 42)

    def test_other_sources_and_stale_results_are_ignored(self):
        for key, value in dict(head_sha="different", event="pull_request", head_branch="other",
                               path="other.yml", head_repository={"id": 9}, repository={"id": 7},
                               conclusion="failure", created_at="2026-12-20T11:00:00Z").items():
            with self.subTest(field=key):
                original = self.run[key]
                self.run[key] = value
                self.assertIsNone(self.check())
                self.run[key] = original

    def test_skipped_job_does_not_count(self):
        self.jobs[0]["conclusion"] = "skipped"
        self.assertIsNone(self.check())
