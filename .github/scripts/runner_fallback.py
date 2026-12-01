"""One-shot queue fallback for the trusted default-branch workflow."""
import json
import os
import subprocess
import time
from datetime import datetime, timezone
from urllib.parse import quote

QUEUE_LIMIT = 180
POLL_INTERVAL = 10
CANCEL_LIMIT = 90
TITLES = {
    "Build iOS IPA | auto | publish=true": "true",
    "Build iOS IPA | auto | publish=false": "false",
}


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True, timeout=30).strip()


def api(path):
    return json.loads(gh("api", path))


def queued(run, jobs):
    """Never interrupt a runner that has been assigned or started."""
    if run.get("status") not in ("queued", "in_progress"):
        return False
    builds = [j for j in jobs if j.get("name") == "build"]
    return len(builds) == 1 and (
        builds[0].get("status") == "queued"
        and builds[0].get("labels") == ["macos-15"]
        and not builds[0].get("runner_name")
        and not builds[0].get("steps")
    )


def eligible(run, repo):
    return (
        run.get("event") == "workflow_dispatch"
        and run.get("path", "").split("@", 1)[0] == ".github/workflows/build.yml"
        and run.get("head_repository", {}).get("full_name") == repo
        and run.get("display_title") in TITLES
        and bool(run.get("head_branch"))
    )


def same_request(run, event, repo):
    return eligible(run, repo) and all(
        run.get(k) == event.get(k)
        for k in ("id", "run_attempt", "head_sha", "head_branch", "display_title")
    )


def queue_age(run):
    created = datetime.fromisoformat(run["created_at"].replace("Z", "+00:00"))
    return max(0, (datetime.now(timezone.utc) - created).total_seconds())


def switch(event, repo, fetch=api, command=gh, sleep=time.sleep, clock=time.monotonic, age=queue_age):
    if not eligible(event, repo):
        print("Not an eligible auto build.")
        return False
    run_id = event["id"]
    base = f"repos/{repo}/actions/runs/{run_id}"
    branch = event["head_branch"]
    sha = event["head_sha"]
    publish = TITLES[event["display_title"]]
    ref = f"repos/{repo}/git/ref/heads/{quote(branch, safe='/')}"

    def sample():
        run = fetch(base)
        jobs = fetch(f"{base}/jobs?filter=latest")["jobs"]
        return run, jobs

    def unchanged():
        return fetch(ref)["object"]["sha"] == sha

    deadline = clock() + QUEUE_LIMIT + 30
    while clock() < deadline:
        run, jobs = sample()
        if not same_request(run, event, repo) or run["status"] == "completed":
            print("Original request no longer active.")
            return False
        builds = [j for j in jobs if j.get("name") == "build"]
        if builds and not queued(run, jobs):
            print("Build no longer unassigned; retaining original run.")
            return False
        if queued(run, jobs) and age(run) >= QUEUE_LIMIT:
            break
        sleep(POLL_INTERVAL)
    else:
        print("No eligible queued build found within the observation window.")
        return False

    # Recheck both branch and job directly before cancellation. GitHub provides
    # no atomic compare-and-cancel operation; a runner may start in this window.
    if not unchanged():
        print("Branch advanced; keeping original run unchanged.")
        return False
    run, jobs = sample()
    if not same_request(run, event, repo) or not queued(run, jobs):
        print("Runner assigned during recheck; retaining original run.")
        return False
    print(f"Cancelling unassigned ARM64 run {run_id}.", flush=True)
    command("api", "-X", "POST", f"{base}/cancel")
    deadline = clock() + CANCEL_LIMIT
    while clock() < deadline:
        run = fetch(base)
        if run.get("status") == "completed":
            if run.get("conclusion") != "cancelled":
                print("Original run finished instead of cancelling; no fallback.")
                return False
            break
        sleep(POLL_INTERVAL)
    else:
        raise RuntimeError("Cancellation not confirmed; refusing duplicate build.")
    if not unchanged():
        raise RuntimeError("Branch advanced after cancellation; refusing stale fallback.")
    # No retry of the dispatch: a transport failure could hide a successful request.
    result = command("workflow", "run", "build.yml", "--ref", branch,
                     "-f", "runner=macos-15-intel", "-f", f"publish={publish}",
                     "-f", f"expected_sha={sha}")
    print(f"Intel fallback dispatched for {sha}: {result}", flush=True)
    return True


if __name__ == "__main__":
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as source:
        event = json.load(source)["workflow_run"]
    switch(event, os.environ["GH_REPO"])
