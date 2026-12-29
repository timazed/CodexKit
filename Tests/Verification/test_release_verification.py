import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[2] / "Scripts"
sys.path.insert(0, str(SCRIPTS))
import ci_evidence as evidence
import ci_plan
import ci_gate
import retry_scheduled_ci
import release_gate
import verify_macos_demo

SHA = "a" * 40
REPOSITORY = "owner/library"


def run(run_id=1, **overrides):
    return dict(id=run_id, head_sha=SHA, workflow_id=17, path=".github/workflows/ci.yml",
                event="push", head_repository=dict(full_name=REPOSITORY),
                repository=dict(full_name=REPOSITORY), status="completed", conclusion="success",
                html_url=f"https://github.com/{REPOSITORY}/actions/runs/{run_id}", **overrides)


def jobs():
    return [dict(name=name, head_sha=SHA, status="completed", conclusion="success")
            for name in sorted(evidence.REQUIRED_JOBS)]


class FixtureAPI:
    repository = REPOSITORY

    def __init__(self, runs=None, job_sets=None):
        self.runs = runs if runs is not None else [run()]
        self.job_sets = job_sets if job_sets is not None else {1: jobs()}
        self.routes = []

    def get(self, route):
        if route != "/actions/workflows/ci.yml":
            raise AssertionError(route)
        return {"id": 17}

    def pages(self, route, field):
        self.routes.append(route)
        if field == "workflow_runs":
            if "head_sha=" + SHA not in route:
                raise AssertionError("Unscoped workflow lookup")
            return iter(self.runs)
        if not route.endswith("/jobs?filter=latest"):
            raise AssertionError("Jobs must come from the latest run attempt")
        return iter(self.job_sets[int(route.split("/")[3])])


class ExactCommitEvidenceTests(unittest.TestCase):
    def test_accepts_complete_exact_commit_without_starting_tests(self):
        api = FixtureAPI()
        proof, pending = evidence.find_evidence(api, SHA)
        self.assertEqual(proof["id"], 1)
        self.assertFalse(pending)
        self.assertEqual(len(api.routes), 2)

    def test_every_mandatory_job_must_execute_successfully(self):
        for name in evidence.REQUIRED_JOBS:
            for invalid in ("missing", "failure", "skipped", "cancelled", "timed_out", "pending", "duplicate", "wrong_sha"):
                with self.subTest(job=name, invalid=invalid):
                    values = jobs()
                    selected = next(j for j in values if j["name"] == name)
                    if invalid == "missing":
                        values.remove(selected)
                    elif invalid == "duplicate":
                        values.append(copy.deepcopy(selected))
                    elif invalid == "wrong_sha":
                        selected["head_sha"] = "b" * 40
                    elif invalid == "pending":
                        selected["status"] = "in_progress"
                    else:
                        selected["conclusion"] = invalid
                    self.assertIsNone(evidence.find_evidence(FixtureAPI(job_sets={1: values}), SHA)[0])

    def test_fork_pr_wrong_workflow_and_other_commits_cannot_certify_release(self):
        changes = [dict(head_sha="b" * 40), dict(workflow_id=99), dict(path=".github/workflows/other.yml"),
                   dict(event="pull_request"), dict(event="pull_request_target"),
                   dict(head_repository=dict(full_name="fork/library")), dict(repository=dict(full_name="fork/library")),
                   dict(head_repository=None)]
        for change in changes:
            with self.subTest(change=change):
                candidate = {**run(), **change}
                self.assertIsNone(evidence.find_evidence(FixtureAPI([candidate]), SHA)[0])

    def test_failed_latest_run_cannot_fall_back_to_an_old_pass(self):
        for failure in ("failure", "cancelled", "timed_out", "skipped", None):
            with self.subTest(failure=failure), self.assertRaises(evidence.EvidenceError):
                evidence.find_evidence(FixtureAPI([run(), {**run(2), "conclusion": failure}]), SHA)

    def test_pending_same_commit_can_reuse_an_existing_complete_proof(self):
        proof, pending = evidence.find_evidence(FixtureAPI([run(), {**run(2), "status": "in_progress"}]), SHA)
        self.assertTrue(pending)
        self.assertEqual(proof["id"], 1)

    def test_newer_pending_run_waits_instead_of_rejecting_old_failure_or_using_old_pass(self):
        for failure in ("failure", "cancelled", "timed_out"):
            with self.subTest(failure=failure):
                candidates = [run(), {**run(2), "conclusion": failure},
                              {**run(3), "status": "in_progress", "conclusion": None}]
                self.assertEqual(evidence.find_evidence(FixtureAPI(candidates), SHA), (None, True))
                candidates[-1] = run(3)
                self.assertEqual(evidence.find_evidence(FixtureAPI(candidates, {3: jobs()}), SHA)[0]["id"], 3)
                candidates[-1] = {**run(3), "conclusion": "failure"}
                with self.assertRaises(evidence.EvidenceError):
                    evidence.find_evidence(FixtureAPI(candidates), SHA)

    def test_older_pending_run_cannot_override_newer_failure(self):
        candidates = [{**run(), "status": "in_progress"}, {**run(2), "conclusion": "failure"}]
        with self.assertRaises(evidence.EvidenceError):
            evidence.find_evidence(FixtureAPI(candidates), SHA)

    def test_current_run_does_not_certify_itself(self):
        self.assertEqual(evidence.find_evidence(FixtureAPI(), SHA, exclude_run_id="1"), (None, False))

    def test_reuse_only_run_must_resolve_to_an_original_full_run(self):
        skipped = [{**job, "conclusion": "skipped"} for job in jobs()]
        api = FixtureAPI([run(2), run()], {1: jobs(), 2: skipped})
        self.assertEqual(evidence.find_evidence(api, SHA)[0]["id"], 1)
        self.assertIsNone(evidence.find_evidence(FixtureAPI([run(2)], {2: skipped}), SHA)[0])

    def test_optional_extended_failure_invalidates_evidence(self):
        for conclusion in ("failure", "cancelled", "timed_out"):
            values = jobs() + [dict(name="Extended stress", status="completed", conclusion=conclusion)]
            self.assertFalse(evidence.complete_jobs(values, SHA))
        self.assertTrue(evidence.complete_jobs(jobs() + [dict(name="Extended stress", status="completed", conclusion="skipped")], SHA))

    def test_routine_pass_cannot_certify_release(self):
        values = [{**job, "conclusion": "skipped"} if job["name"] in {
            "SDK (minimum)", "Demo (iOS)", "Demo (macOS)", "Build iOS 17 verifier", "Demo (iOS 17)"
        } else job for job in jobs()]
        self.assertIsNone(evidence.find_evidence(FixtureAPI(job_sets={1: values}), SHA)[0])
        api = FixtureAPI([run(2), run()], {1: jobs(), 2: values})
        self.assertEqual(evidence.find_evidence(api, SHA)[0]["id"], 1)

    def test_release_dispatch_requires_comprehensive_verification(self):
        api = evidence.GitHub(REPOSITORY, token="fixture")
        for main_sha, expected_ref in ((SHA, "main"), ("b" * 40, "v2.0.0")):
            with self.subTest(main_sha=main_sha), \
                 patch.object(api, "get", return_value={"object": {"sha": main_sha}}) as get, \
                 patch.object(evidence.urllib.request, "urlopen") as request:
                request.return_value.__enter__.return_value.status = 204
                api.dispatch_ci("v2.0.0", SHA)
            get.assert_called_once_with("/git/ref/heads/main")
            body = json.loads(request.call_args.args[0].data)
            self.assertEqual(body, {"ref": expected_ref, "inputs": {"extended": True}})

    def test_dispatch_ref_lookup_failure_does_not_dispatch_unverified_ref(self):
        api = evidence.GitHub(REPOSITORY, token="fixture")
        with patch.object(api, "get", side_effect=OSError("offline")), \
             patch.object(evidence.urllib.request, "urlopen") as dispatch, self.assertRaises(OSError):
            api.dispatch_ci("v2.0.0", SHA)
        dispatch.assert_not_called()

    def test_api_failure_fails_release_closed(self):
        with patch.object(FixtureAPI, "get", side_effect=OSError("offline")), self.assertRaises(OSError):
            release_gate.require_evidence(FixtureAPI(), SHA)

    def test_missing_proof_does_not_wait_or_replace_verification(self):
        with patch.object(release_gate.time, "sleep") as sleep, self.assertRaises(evidence.EvidenceError):
            release_gate.require_evidence(FixtureAPI([]), SHA, wait_seconds=480)
        sleep.assert_not_called()

    def test_pending_verification_waits_and_then_requires_a_real_pass(self):
        clock = [0]
        with patch.object(release_gate, "find_evidence", side_effect=[(None, True), (run(), False)]), \
             patch.object(release_gate.time, "monotonic", side_effect=lambda: clock[0]), \
             patch.object(release_gate.time, "sleep", side_effect=lambda seconds: clock.__setitem__(0, clock[0] + seconds)):
            self.assertEqual(release_gate.require_evidence(FixtureAPI(), SHA, 20)["id"], 1)
        self.assertEqual(clock[0], 15)

    def test_missing_verification_is_dispatched_only_once_then_requires_a_pass(self):
        clock = [0]
        with patch.object(release_gate, "find_evidence", side_effect=[(None, False), (None, False), (run(), False)]), \
             patch.object(release_gate.time, "monotonic", side_effect=lambda: clock[0]), \
             patch.object(release_gate.time, "sleep", side_effect=lambda seconds: clock.__setitem__(0, clock[0] + seconds)), \
             patch.object(evidence.GitHub, "dispatch_ci") as dispatch:
            self.assertEqual(release_gate.require_evidence(FixtureAPI(), SHA, 60, dispatch)["id"], 1)
            dispatch.assert_called_once_with()

    def test_failed_verification_is_not_automatically_retried(self):
        api = FixtureAPI([{**run(), "conclusion": "failure"}])
        with patch.object(evidence.GitHub, "dispatch_ci") as dispatch, self.assertRaises(evidence.EvidenceError):
            release_gate.require_evidence(api, SHA, 60, dispatch)
        dispatch.assert_not_called()

    def test_pending_timeout_never_becomes_a_pass(self):
        clock = [0]
        with patch.object(release_gate, "find_evidence", return_value=(None, True)), \
             patch.object(release_gate.time, "monotonic", side_effect=lambda: clock[0]), \
             patch.object(release_gate.time, "sleep", side_effect=lambda seconds: clock.__setitem__(0, clock[0] + seconds)), \
             self.assertRaises(evidence.EvidenceError):
            release_gate.require_evidence(FixtureAPI(), SHA, 20)
        self.assertEqual(clock[0], 20)

    def test_full_commit_identity_is_required(self):
        for sha in ("main", "a" * 7, "../main", SHA + "\n"):
            with self.subTest(sha=sha), self.assertRaises(evidence.EvidenceError):
                evidence.find_evidence(FixtureAPI(), sha)

    def test_pagination_reads_all_pages_and_is_bounded(self):
        api = evidence.GitHub(REPOSITORY)
        with patch.object(api, "get", side_effect=[{"jobs": [{}] * 100}, {"jobs": [{}]}]):
            self.assertEqual(len(list(api.pages("/jobs", "jobs"))), 101)
        with patch.object(api, "get", return_value={"jobs": [{}] * 100}), self.assertRaises(evidence.EvidenceError):
            list(api.pages("/jobs", "jobs"))


class VerificationPlanningTests(unittest.TestCase):
    def test_push_and_all_pr_branches_use_routine_checks(self):
        for event_name in ("push", "pull_request", "workflow_dispatch"):
            for branch in ("codex/task", "feature/task", "main"):
                event = dict(pull_request=dict(head=dict(ref=branch)))
                plan = ci_plan.verification_plan(event_name, event)
                self.assertFalse(plan["extended"])
                self.assertEqual([p["profile"] for p in plan["sdk_matrix"]["include"]], ["current"])

    def test_schedule_manual_and_force_select_complete_matrix(self):
        for event_name, event, force in (("schedule", {}, False),
                                        ("workflow_dispatch", {"inputs": {"extended": True}}, False),
                                        ("workflow_dispatch", {"inputs": {"extended": "true"}}, False),
                                        ("push", {}, True)):
            plan = ci_plan.verification_plan(event_name, event, force)
            self.assertTrue(plan["extended"])
            self.assertEqual(plan["sdk_matrix"]["include"][1]["runner"], "macos-15")
            self.assertEqual([p["profile"] for p in plan["sdk_matrix"]["include"]], ["current", "minimum"])

    def test_false_dispatch_input_does_not_enable_extended_checks(self):
        for value in (False, "false", "", None):
            self.assertFalse(ci_plan.verification_plan("workflow_dispatch", {"inputs": {"extended": value}})["extended"])

    def test_outputs_are_valid_actions_boolean_and_matrix_json(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            event = root / "event.json"
            event.write_text('{}')
            environment = dict(GITHUB_EVENT_PATH=str(event), GITHUB_EVENT_NAME="schedule",
                               GITHUB_OUTPUT=str(root / "output"), GITHUB_STEP_SUMMARY=str(root / "summary"))
            with patch.dict(os.environ, environment), patch.object(sys, "argv", ["ci_plan"]):
                ci_plan.main()
            outputs = dict(line.split("=", 1) for line in (root / "output").read_text().splitlines())
            self.assertEqual(outputs["extended"], "true")
            self.assertEqual(len(json.loads(outputs["sdk_matrix"])["include"]), 2)


class VerificationGateTests(unittest.TestCase):
    def results(self, extended):
        return {"plan": {"result": "success", "outputs": {"extended": str(extended).lower()}},
                **{name: {"result": "success"} for name in ci_gate.CORE_JOBS},
                **{name: {"result": "success" if extended else "skipped"} for name in ci_gate.EXTENDED_JOBS}}

    def test_routine_and_comprehensive_results_pass(self):
        for extended in (False, True):
            ci_gate.validate_results(self.results(extended))

    def test_gate_reports_all_incomplete_jobs(self):
        needs = self.results(True)
        needs["sdk"]["result"] = "cancelled"
        needs["build-minimum-simulator"]["result"] = "cancelled"
        needs["minimum-simulator"]["result"] = "skipped"
        with self.assertRaisesRegex(ValueError, "sdk was cancelled.*build-minimum-simulator was cancelled.*minimum-simulator was skipped"):
            ci_gate.validate_results(needs)

    def test_selected_jobs_cannot_fail_cancel_or_skip(self):
        for extended in (False, True):
            required = ("plan",) + ci_gate.CORE_JOBS + (ci_gate.EXTENDED_JOBS if extended else ())
            for name in required:
                for result in ("failure", "cancelled", "skipped", ""):
                    with self.subTest(extended=extended, job=name, result=result):
                        needs = self.results(extended)
                        needs[name]["result"] = result
                        with self.assertRaises(ValueError):
                            ci_gate.validate_results(needs)

    def test_missing_mode_and_missing_jobs_fail_closed(self):
        needs = self.results(False)
        needs["plan"]["outputs"] = {}
        with self.assertRaises(ValueError):
            ci_gate.validate_results(needs)
        for name in ci_gate.CORE_JOBS + ci_gate.EXTENDED_JOBS:
            needs = self.results(True)
            del needs[name]
            with self.assertRaises(ValueError):
                ci_gate.validate_results(needs)

    def test_unexpected_extended_execution_is_not_ignored(self):
        for result in ("success", "failure", "cancelled"):
            needs = self.results(False)
            needs["demos"]["result"] = result
            with self.assertRaises(ValueError):
                ci_gate.validate_results(needs)


class ReleaseNotesAndTagTests(unittest.TestCase):
    def test_only_the_matching_nonempty_changelog_entry_is_published(self):
        changelog = "# Changes\n## [Unreleased]\nLater\n## [2.0.0-alpha.31] - today\nActual notes\n## [2.0.0-alpha.30]\nOld\n"
        self.assertEqual(release_gate.release_notes("v2.0.0-alpha.31", changelog), "Actual notes\n")
        for invalid in ("## [Unreleased]\nLater", "## [2.0.0-alpha.31]\n", changelog + "## [2.0.0-alpha.31]\nDuplicate"):
            with self.assertRaises(evidence.EvidenceError):
                release_gate.release_notes("v2.0.0-alpha.31", invalid)

    def test_invalid_tag_never_reaches_git(self):
        with patch.object(release_gate.subprocess, "check_output") as git:
            for tag in ("main", "--help", "v1.2.3; touch bad", "v1.2.3\n", "cloud-v0.1.0"):
                with self.subTest(tag=tag), self.assertRaises(evidence.EvidenceError):
                    release_gate.release_commit(tag)
            git.assert_not_called()

    def test_tag_must_resolve_to_a_commit_reachable_from_main(self):
        with patch.object(release_gate.subprocess, "check_output", return_value=SHA + "\n") as resolve, \
             patch.object(release_gate.subprocess, "run") as ancestry:
            self.assertEqual(release_gate.release_commit("v2.0.0-alpha.31"), SHA)
            self.assertIn("refs/tags/v2.0.0-alpha.31^{commit}", resolve.call_args.args[0])
            ancestry.assert_called_once_with(["git", "merge-base", "--is-ancestor", SHA, "origin/main"], check=True)
        with patch.object(release_gate.subprocess, "check_output", return_value=SHA), \
             patch.object(release_gate.subprocess, "run", side_effect=subprocess.CalledProcessError(1, "git")), \
             self.assertRaises(subprocess.CalledProcessError):
            release_gate.release_commit("v2.0.0-alpha.31")


class MacDemoReportTests(unittest.TestCase):
    def test_wrong_phase_mode_or_run_cannot_reuse_a_previous_report(self):
        valid = dict(runID="current", mode="smoke", phase="reopen", passed=True, checks=["cold receipt"])
        verify_macos_demo.validate_report(valid, "current", "smoke", "reopen")
        for change in (dict(runID="old"), dict(mode="full"), dict(phase="initial"), dict(passed=False), dict(checks=[])):
            with self.subTest(change=change), self.assertRaises(RuntimeError):
                verify_macos_demo.validate_report({**valid, **change}, "current", "smoke", "reopen")


class ScheduledRecoveryTests(unittest.TestCase):
    def setUp(self):
        self.run_info = dict(event="schedule", head_branch="main", head_repository={"full_name": "org/repo"},
                             path=".github/workflows/ci.yml", run_attempt=1, conclusion="failure")
        self.jobs = {name: dict(name=name, conclusion="success", steps=[{}])
                     for name in evidence.REQUIRED_JOBS | {"Verification plan"}}
        self.jobs["Verification gate v1"]["conclusion"] = "failure"
        self.jobs["Build iOS 17 verifier"].update(id=2, conclusion="cancelled", steps=[])
        self.jobs["Demo (iOS 17)"].update(conclusion="skipped", steps=[])
        self.message = "The job was not acquired by Runner of type hosted even after multiple attempts"

    def get(self, route):
        if route == "/actions/runs/1":
            return self.run_info
        self.assertEqual(route, "/check-runs/2/annotations")
        return [{"message": self.message}]

    def pages(self, route, key):
        self.assertEqual((route, key), ("/actions/runs/1/attempts/1/jobs", "jobs"))
        return self.jobs.values()

    def eligible(self):
        return retry_scheduled_ci.should_retry(self, 1, "org/repo")

    def test_capacity_failure_and_skipped_dependent_qualify_only_once(self):
        self.assertTrue(self.eligible())
        self.run_info["run_attempt"] = 2
        self.assertFalse(self.eligible())

    def test_excludes_untrusted_or_unscheduled_runs(self):
        for key, value in dict(event="pull_request", head_branch="other", head_repository={"full_name": "fork/repo"},
                               path="other.yml", conclusion="cancelled").items():
            with patch.dict(self.run_info, {key: value}):
                self.assertFalse(self.eligible())

    def test_never_retry_real_failures_incomplete_evidence_or_started_jobs(self):
        for result in ("failure", "skipped", "cancelled"):
            with patch.dict(self.jobs["SDK (current)"], conclusion=result):
                self.assertFalse(self.eligible())
        del self.jobs["SDK (current)"]
        self.assertFalse(self.eligible())

    def test_requires_explicit_acquisition_error(self):
        self.message = "Cancelled by user"
        self.assertFalse(self.eligible())


if __name__ == "__main__":
    unittest.main()
