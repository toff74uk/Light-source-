"""Reuse only successful push checks from this branch, workflow and commit."""
import datetime as dt
import json
import os
import subprocess
import urllib.parse


def github(endpoint):
    response = subprocess.run(["gh", "api", f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/{endpoint}"],
                              capture_output=True, check=True, timeout=15)
    return json.loads(response.stdout)


def verified_run(branch, sha, repo_id, now, api=github):
    query = urllib.parse.urlencode(dict(branch=branch, event="push", head_sha=sha, per_page=1))
    runs = api("workflows/ios.yml/runs?" + query)["workflow_runs"]
    if not runs:
        return None
    run = runs[0]
    if (run["event"] != "push" or run["conclusion"] != "success" or run["head_sha"] != sha
            or run["head_branch"] != branch or run["path"] != ".github/workflows/ios.yml"
            or run["repository"]["id"] != repo_id or run["head_repository"]["id"] != repo_id):
        return None
    age = now - dt.datetime.fromisoformat(run["created_at"].replace("Z", "+00:00"))
    if not dt.timedelta() <= age <= dt.timedelta(hours=24):
        return None
    run_id = int(run["id"])
    jobs = api(f"runs/{run_id}/jobs?per_page=100")["jobs"]
    passed = {job["name"] for job in jobs if job["conclusion"] == "success"}
    if "Compile check" not in passed:
        return None
    return run_id


if __name__ == "__main__":
    try:
        verified = verified_run(os.environ["GITHUB_REF_NAME"], os.environ["GITHUB_SHA"],
                                int(os.environ["GITHUB_REPOSITORY_ID"]), dt.datetime.now(dt.timezone.utc))
    except (OSError, subprocess.SubprocessError, AttributeError, ValueError, TypeError, KeyError, IndexError):
        verified = None
    if verified:
        print(f"Reusing checks from push run {verified} for this commit.")
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            print(f"verified={verified}", file=output)
    else:
        print("No recent verified push available. Running all checks.")
