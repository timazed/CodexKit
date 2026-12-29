"""Recover a scheduled run only when GitHub could not assign macOS runners."""
import os
import subprocess

from ci_evidence import GitHub, REQUIRED_JOBS


def should_retry(api, run_id, repository):
    route = f"/actions/runs/{run_id}"
    run = api.get(route)
    if not (run["event"] == "schedule" and run["head_branch"] == "main"
            and run["head_repository"]["full_name"] == repository
            and run["path"] == ".github/workflows/ci.yml"
            and run["run_attempt"] == 1 and run["conclusion"] == "failure"):
        return False

    jobs = list(api.pages(route + "/attempts/1/jobs", "jobs"))
    by_name = {job["name"]: job for job in jobs}
    if len(by_name) != len(jobs) or by_name.keys() != REQUIRED_JOBS | {"Verification plan"}:
        return False
    if (by_name.pop("Verification plan")["conclusion"] != "success"
            or by_name.pop("Verification gate v1")["conclusion"] != "failure"):
        return False

    missed = False
    for name, job in by_name.items():
        if job["conclusion"] == "success":
            continue
        if (name == "Demo (iOS 17)" and job["conclusion"] == "skipped"
                and by_name["Build iOS 17 verifier"]["conclusion"] == "cancelled"):
            continue
        if job["conclusion"] != "cancelled" or job.get("steps") != []:
            return False
        annotations = api.get(f"/check-runs/{job['id']}/annotations")
        if not any("job was not acquired by Runner of type hosted" in a["message"] for a in annotations):
            return False
        missed = True
    return missed


if __name__ == "__main__":
    repo = os.environ["GITHUB_REPOSITORY"]
    run_id = int(os.environ["RUN_ID"])
    if should_retry(GitHub(repo), run_id, repo):
        # Keep all release evidence in a single attempt, including skipped dependencies.
        subprocess.run(["gh", "run", "rerun", str(run_id), "--repo", repo], check=True)
    else:
        print("No eligible hosted runner acquisition failure.")
