"""Unit tests for queue_checked.py.

Run from the repository root:

  python3 -m unittest discover -s .github/scripts -v

The GitHub API is replaced by a fake, so the tests need no network access or
token. Only the standard library is used.
"""
import base64
import io
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import queue_checked  # noqa: E402
import release  # noqa: E402

SHA = "6e88c33aaf89c11754c26881b4f2c815aa24a007"
OTHER_SHA = "e2b2501b" + "0" * 32
PUSH_TO_MAIN = {
    "GITHUB_EVENT_NAME": "push",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_SHA": SHA,
    "GITHUB_REPOSITORY": "cucumberswift/CucumberSwift",
    "GITHUB_WORKFLOW_REF": "cucumberswift/CucumberSwift/.github/workflows/CI.yml@refs/heads/main",
}


def run(head_sha=SHA, event="merge_group", conclusion="success", run_id=37933711065, status=None):
    return {"id": run_id, "head_sha": head_sha, "event": event, "conclusion": conclusion,
            "status": status or ("completed" if conclusion else "in_progress")}


class FakeApi:
    """Answers every call with one response, and records the paths asked for."""

    def __init__(self, response=None, error=None):
        self.response = response
        self.error = error
        self.paths = []

    def __call__(self, path):
        self.paths.append(path)
        if self.error:
            raise queue_checked.QueueLookupError(self.error)
        return self.response


PARENT_SHA = "de265cf6" + "1" * 32
GRANDPARENT_SHA = "7a8b6c73" + "2" * 32
REPO = "repos/cucumberswift/CucumberSwift"
SCRIPTS = os.path.dirname(os.path.abspath(__file__))
RELEASE_YML = os.path.join(SCRIPTS, "..", "workflows", "release.yml")


def plist(version, extra=""):
    return ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\">\n<dict>\n"
            f"\t<key>CFBundleName</key>\n\t<string>CucumberSwift{extra}</string>\n"
            f"\t<key>CFBundleShortVersionString</key>\n\t<string>{version}</string>\n"
            f"\t<key>CFBundleVersion</key>\n\t<string>{version}</string>\n</dict>\n</plist>\n")


def contents(text):
    return {"encoding": "base64", "content": base64.b64encode(text.encode("utf-8")).decode()}


def version_commit(sha=SHA, parent=PARENT_SHA, version="6.4.1", message=None,
                   login=queue_checked.RELEASE_BOT, name=queue_checked.RELEASE_BOT,
                   files=(queue_checked.VERSION_FILE,)):
    """A commit as GET repos/{repo}/commits/{sha} returns it, trimmed to what is read."""
    return {
        "sha": sha,
        "commit": {"message": release.VERSION_MESSAGE.format(version) if message is None else message,
                   "author": {"name": name}},
        "author": {"login": login, "type": "Bot"},
        "parents": [{"sha": parent}],
        "files": [{"filename": f, "status": "modified"} for f in files],
    }


class RoutedApi:
    """Answers each path from a dict. A path it does not know has no runs, is a
    commit that is not a version commit, or is a file that does not exist.
    Records the paths asked for."""

    def __init__(self, responses):
        self.responses = responses
        self.paths = []

    def __call__(self, path):
        self.paths.append(path)
        if path in self.responses:
            return self.responses[path]
        if "/actions/workflows/" in path:
            return {"workflow_runs": []}
        if "/commits/" in path:
            return {"commit": {"message": "fix: something (#1)"}}
        raise queue_checked.QueueLookupError(f"HTTP 404 for {path}")


def runs_path(sha):
    return f"{REPO}/actions/workflows/CI.yml/runs?head_sha={sha}&event=merge_group&per_page=100"


def release_push(commit=None, before="6.4.0", after="6.4.1", parent_runs=None, extra_routes=None):
    """The API as a release's push to main sees it: a version commit on PARENT_SHA,
    which a merge queue run passed unless parent_runs says otherwise."""
    routes = {
        f"{REPO}/commits/{SHA}": commit or version_commit(),
        f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={PARENT_SHA}": contents(plist(before)),
        f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={SHA}": contents(plist(after)),
        runs_path(PARENT_SHA): {"workflow_runs": [run(head_sha=PARENT_SHA)] if parent_runs is None else parent_runs},
    }
    routes.update(extra_routes or {})
    return RoutedApi(routes)


def decide(environ, api):
    with redirect_stdout(io.StringIO()) as output:
        result = queue_checked.decide(environ, api)
    return result, output.getvalue()


class WorkflowFileTests(unittest.TestCase):
    def test_the_file_name_comes_from_the_workflow_ref(self):
        self.assertEqual(queue_checked.workflow_file(PUSH_TO_MAIN["GITHUB_WORKFLOW_REF"]), "CI.yml")

    def test_a_ref_that_names_no_workflow_file_is_an_error(self):
        for ref in ["", "CI.yml", "cucumberswift/CucumberSwift/CI.yml@refs/heads/main",
                    "cucumberswift/CucumberSwift/.github/workflows/../CI.yml@refs/heads/main"]:
            with self.subTest(ref=ref), self.assertRaises(queue_checked.QueueLookupError):
                queue_checked.workflow_file(ref)


class QueueCheckedTests(unittest.TestCase):
    def test_a_commit_that_passed_the_queue_is_checked(self):
        api = FakeApi({"workflow_runs": [run()]})
        result, output = decide(PUSH_TO_MAIN, api)
        self.assertTrue(result)
        self.assertIn("37933711065", output)
        self.assertEqual(api.paths, [
            f"repos/cucumberswift/CucumberSwift/actions/workflows/CI.yml/runs"
            f"?head_sha={SHA}&event=merge_group&per_page=100"
        ])

    def test_a_commit_with_no_queue_run_is_not_checked(self):
        result, output = decide(PUSH_TO_MAIN, FakeApi({"total_count": 0, "workflow_runs": []}))
        self.assertFalse(result)
        self.assertIn("the full CI runs", output)

    def test_runs_that_do_not_match_the_query_are_ignored(self):
        for other in [run(head_sha=OTHER_SHA), run(event="push"), run(event="pull_request"),
                      run(conclusion="failure"), run(conclusion="cancelled"),
                      run(conclusion="timed_out"), run(conclusion="skipped"), "not a run"]:
            with self.subTest(run=other):
                result, _ = decide(PUSH_TO_MAIN, FakeApi({"workflow_runs": [other]}))
                self.assertFalse(result)

    def test_a_queue_run_still_going_counts(self):
        for status in ["queued", "in_progress", "waiting", "pending", "requested"]:
            with self.subTest(status=status):
                result, _ = decide(PUSH_TO_MAIN, FakeApi({"workflow_runs": [run(conclusion=None, status=status)]}))
                self.assertTrue(result)

    def test_a_completed_run_with_no_conclusion_does_not_count(self):
        result, _ = decide(PUSH_TO_MAIN, FakeApi({"workflow_runs": [run(conclusion=None, status="completed")]}))
        self.assertFalse(result)

    def test_one_passing_run_among_others_is_enough(self):
        api = FakeApi({"workflow_runs": [run(conclusion="failure", run_id=1), run(run_id=2)]})
        result, output = decide(PUSH_TO_MAIN, api)
        self.assertTrue(result)
        self.assertIn("run 2 ", output)


class VersionCommitTests(unittest.TestCase):
    def test_a_release_version_commit_on_a_checked_parent_skips_everything(self):
        api = release_push()
        result, output = decide(PUSH_TO_MAIN, api)
        self.assertEqual(result, queue_checked.VERSION)
        self.assertIn(f"version commit on {PARENT_SHA}", output)
        self.assertIn("Nothing runs", output)
        self.assertEqual(api.paths[0], runs_path(SHA))
        self.assertEqual(api.paths[-1], runs_path(PARENT_SHA))

    def test_a_version_commit_that_changes_another_file_runs_everything(self):
        api = release_push(version_commit(files=(queue_checked.VERSION_FILE, "Sources/CucumberSwift/Runner/Cucumber.swift")))
        result, output = decide(PUSH_TO_MAIN, api)
        self.assertFalse(result)
        self.assertIn(f"it changes more than {queue_checked.VERSION_FILE}", output)
        self.assertNotIn(runs_path(PARENT_SHA), api.paths)

    def test_a_version_commit_that_changes_only_another_file_runs_everything(self):
        result, _ = decide(PUSH_TO_MAIN, release_push(version_commit(files=("Package.swift",))))
        self.assertFalse(result)

    def test_a_version_commit_that_changes_more_than_the_version_keys_runs_everything(self):
        for before, after in [(plist("6.4.0"), plist("6.4.1", extra="X")),
                              (plist("6.4.0"), plist("6.4.2")),
                              (plist("6.4.0").replace("<key>CFBundleVersion</key>\n\t<string>6.4.0</string>\n", ""),
                               plist("6.4.1").replace("<key>CFBundleVersion</key>\n\t<string>6.4.1</string>\n", ""))]:
            with self.subTest(after=after):
                result, output = decide(PUSH_TO_MAIN, release_push(extra_routes=self.files(before, after)))
                self.assertFalse(result)
                self.assertIn("more than the version keys", output)

    @staticmethod
    def files(before, after):
        return {f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={PARENT_SHA}": contents(before),
                f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={SHA}": contents(after)}

    def test_a_version_like_message_from_someone_else_runs_everything(self):
        for commit in [version_commit(login="ianhlavats", name="Ian Hlavats"),
                       version_commit(login="ianhlavats"),
                       version_commit(name="Ian Hlavats"),
                       version_commit(login="github-actions[bot]", name="github-actions[bot]")]:
            with self.subTest(commit=commit["author"]):
                api = release_push(commit)
                result, output = decide(PUSH_TO_MAIN, api)
                self.assertFalse(result)
                self.assertIn(f"its author is not {queue_checked.RELEASE_BOT}", output)
                self.assertNotIn(runs_path(PARENT_SHA), api.paths)

    def test_a_commit_with_no_author_on_github_runs_everything(self):
        commit = version_commit()
        commit["author"] = None
        result, _ = decide(PUSH_TO_MAIN, release_push(commit))
        self.assertFalse(result)

    def test_other_messages_are_not_version_commits(self):
        for message in ["fix: something (#1)", "chore: set version 6.4", "chore: set version 6.4.1 and more",
                        "[ci skip] Apply automatic changes", "Revert \"chore: set version 6.4.1\""]:
            with self.subTest(message=message):
                result, _ = decide(PUSH_TO_MAIN, release_push(version_commit(message=message)))
                self.assertFalse(result)

    def test_the_version_in_the_message_must_be_the_one_set(self):
        result, _ = decide(PUSH_TO_MAIN, release_push(version_commit(version="6.5.0")))
        self.assertFalse(result)

    def test_a_merge_commit_runs_everything(self):
        commit = version_commit()
        commit["parents"].append({"sha": GRANDPARENT_SHA})
        result, output = decide(PUSH_TO_MAIN, release_push(commit))
        self.assertFalse(result)
        self.assertIn("exactly one parent", output)

    def test_a_parent_that_was_not_checked_runs_everything(self):
        for runs in [[], [run(head_sha=PARENT_SHA, conclusion="failure")],
                     [run(head_sha=PARENT_SHA, conclusion="cancelled")]]:
            with self.subTest(runs=runs):
                result, output = decide(PUSH_TO_MAIN, release_push(parent_runs=runs))
                self.assertFalse(result)
                self.assertIn("the full CI runs", output)

    def test_a_parent_whose_queue_run_is_still_going_counts(self):
        result, _ = decide(PUSH_TO_MAIN, release_push(parent_runs=[run(head_sha=PARENT_SHA, conclusion=None)]))
        self.assertEqual(result, queue_checked.VERSION)

    def test_a_version_commit_on_a_checked_version_commit_counts(self):
        api = release_push(parent_runs=[], extra_routes={
            f"{REPO}/commits/{PARENT_SHA}": version_commit(sha=PARENT_SHA, parent=GRANDPARENT_SHA, version="6.4.0"),
            f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={GRANDPARENT_SHA}": contents(plist("6.3.0")),
            runs_path(GRANDPARENT_SHA): {"workflow_runs": [run(head_sha=GRANDPARENT_SHA)]},
        })
        result, _ = decide(PUSH_TO_MAIN, api)
        self.assertEqual(result, queue_checked.VERSION)

    def test_a_chain_of_version_commits_stops_at_the_limit(self):
        shas = [SHA] + [f"{i:040x}" for i in range(1, queue_checked.MAX_VERSION_COMMITS + 2)]
        routes = {}
        for i, (sha, parent) in enumerate(zip(shas, shas[1:])):
            routes[f"{REPO}/commits/{sha}"] = version_commit(sha=sha, parent=parent, version=f"6.{9 - i}.0")
            routes[f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={sha}"] = contents(plist(f"6.{9 - i}.0"))
        routes[f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={shas[-1]}"] = contents(plist(f"6.{9 - len(shas) + 1}.0"))
        routes[runs_path(shas[-1])] = {"workflow_runs": [run(head_sha=shas[-1])]}
        api = RoutedApi(routes)
        result, _ = decide(PUSH_TO_MAIN, api)
        self.assertFalse(result)
        self.assertNotIn(runs_path(shas[-1]), api.paths)

    def test_a_lookup_failure_runs_everything_with_a_warning(self):
        api = release_push()
        del api.responses[f"{REPO}/contents/{queue_checked.VERSION_FILE}?ref={SHA}"]
        result, output = decide(PUSH_TO_MAIN, api)
        self.assertFalse(result)
        self.assertIn("::warning::", output)

    def test_a_version_commit_is_never_looked_up_off_main(self):
        api = release_push()
        result, _ = decide(dict(PUSH_TO_MAIN, GITHUB_REF="refs/heads/support/5.x"), api)
        self.assertFalse(result)
        self.assertEqual(api.paths, [])


class AgreesWithReleaseTests(unittest.TestCase):
    """queue_checked.py recognises what release.py and release.yml make."""

    def setUp(self):
        with open(RELEASE_YML, encoding="utf-8") as handle:
            self.workflow = handle.read()

    def test_the_version_message_is_a_version_commit(self):
        self.assertTrue(release.VERSION_COMMIT.match(release.VERSION_MESSAGE.format("6.4.1")))

    def test_the_version_file_is_the_one_the_release_sets(self):
        self.assertEqual(re.findall(r"^  PLIST: (\S+)$", self.workflow, re.MULTILINE), [queue_checked.VERSION_FILE])

    def test_the_release_bot_is_the_release_apps_bot(self):
        # release.py makes the version commit as RELEASE_BOT, the bot of the app whose token pushes it.
        self.assertEqual(re.findall(r"^ +RELEASE_BOT: (.+)$", self.workflow, re.MULTILINE),
                         ["${{ steps.app.outputs.app-slug }}[bot]"])
        self.assertIn("RELEASE_APP_CLIENT_ID", self.workflow)

    def test_the_latest_version_commit_in_the_history_is_by_the_release_bot(self):
        # Needs the history, so it runs in a full clone and is skipped in a shallow one.
        log = subprocess.run(["git", "-C", SCRIPTS, "log", "-1", "--format=%an%x00%s", "--fixed-strings",
                              f"--grep={release.VERSION_MESSAGE.format('')}"],
                             capture_output=True, text=True)
        if log.returncode != 0 or not log.stdout.strip():
            self.skipTest("no version commit in this checkout's history")
        author, subject = log.stdout.strip().split("\0", 1)
        self.assertTrue(subject.startswith(release.VERSION_MESSAGE.format("")))
        self.assertEqual(author, queue_checked.RELEASE_BOT)


PR_NUMBER = 639
PR_HEAD = "c0ffee00" + "3" * 32
TREE = "a7ee0000" + "4" * 32
OTHER_TREE = "0e7e0000" + "5" * 32
PR_RUN = 47074144677
MERGE_GROUP = {
    **PUSH_TO_MAIN,
    "GITHUB_EVENT_NAME": "merge_group",
    "GITHUB_REF": f"refs/heads/gh-readonly-queue/main/pr-{PR_NUMBER}-{PARENT_SHA}",
}


RUN_BASE = "ba5e0000" + "7" * 32


def pr_run(run_id=PR_RUN, base=RUN_BASE, number=PR_NUMBER, **changes):
    """A pull_request run on PR_HEAD that merged it with `base`, as the API lists it."""
    entry = {**run(head_sha=PR_HEAD, event="pull_request", run_id=run_id, **changes)}
    entry["pull_requests"] = [] if base is None else [{"number": number, "base": {"sha": base}}]
    return entry


def job(name, conclusion="success"):
    return {"name": name, "conclusion": conclusion}


JOBS = [job("Changed files"), job("iOS tests"), job("iOS tests (Xcode 16)", "skipped"),
        job("Carthage tests"), job("Fixture tests (SwiftTestingPackage)"),
        job("Mutation testing fixture", "skipped"), job("CI gate")]


def jobs_path(run_id=PR_RUN, page=1):
    return f"{REPO}/actions/runs/{run_id}/jobs?filter=latest&per_page=100&page={page}"


def pr_runs_path(sha=PR_HEAD):
    return f"{REPO}/actions/workflows/CI.yml/runs?head_sha={sha}&event=pull_request&per_page=100"


def queue_entry(tree=TREE, head_tree=TREE, parents=(PARENT_SHA,), compare="ahead",
                pr_runs=None, jobs=None, extra_routes=None):
    """The API as a merge_group run for pull request PR_NUMBER sees it: by default
    the queue's commit SHA on PARENT_SHA has the tree of the pull request's head,
    which contains PARENT_SHA, and whose CI run PR_RUN passed with JOBS."""
    routes = {
        f"{REPO}/pulls/{PR_NUMBER}": {"number": PR_NUMBER, "head": {"sha": PR_HEAD}},
        f"{REPO}/git/commits/{SHA}": {"tree": {"sha": tree}, "parents": [{"sha": p} for p in parents]},
        f"{REPO}/git/commits/{PR_HEAD}": {"tree": {"sha": head_tree}, "parents": [{"sha": GRANDPARENT_SHA}]},
        f"{REPO}/compare/{PARENT_SHA}...{PR_HEAD}": {"status": compare},
        f"{REPO}/compare/{RUN_BASE}...{PR_HEAD}": {"status": "ahead"},
        pr_runs_path(): {"workflow_runs": [pr_run()] if pr_runs is None else pr_runs},
        jobs_path(): {"total_count": len(JOBS if jobs is None else jobs), "jobs": JOBS if jobs is None else jobs},
    }
    routes.update(extra_routes or {})
    return RoutedApi(routes)


def passed(environ, api):
    with redirect_stdout(io.StringIO()) as output:
        result = queue_checked.pull_request_passed(environ, api)
    return result, output.getvalue()


class PullRequestPassedTests(unittest.TestCase):
    def test_the_same_tree_as_a_passing_pull_request_run_skips_the_jobs_that_passed(self):
        names, output = passed(MERGE_GROUP, queue_entry())
        self.assertEqual(names, ["CI gate", "Carthage tests", "Changed files",
                                 "Fixture tests (SwiftTestingPackage)", "iOS tests"])
        self.assertIn(str(PR_RUN), output)
        self.assertIn("(pr_passed): CI gate, Carthage tests", output)

    def test_jobs_skipped_on_the_pull_request_still_run(self):
        names, _ = passed(MERGE_GROUP, queue_entry())
        self.assertNotIn("iOS tests (Xcode 16)", names)
        self.assertNotIn("Mutation testing fixture", names)

    def test_a_different_tree_runs_everything(self):
        api = queue_entry(tree=OTHER_TREE)
        names, output = passed(MERGE_GROUP, api)
        self.assertEqual(names, [])
        self.assertIn("main moved, or the queue groups pull requests", output)
        self.assertNotIn(pr_runs_path(), api.paths)

    def test_a_grouped_entry_runs_everything(self):
        # The second entry of a group builds on the first entry's queue commit,
        # which the pull request's head doesn't contain, so its tree has the
        # first entry's changes too.
        first_entry = "f1e57000" + "6" * 32
        environ = {**MERGE_GROUP, "GITHUB_REF": f"refs/heads/gh-readonly-queue/main/pr-{PR_NUMBER}-{first_entry}"}
        for api in [queue_entry(tree=OTHER_TREE, parents=(first_entry,)),
                    queue_entry(parents=(first_entry,), compare="diverged",
                                extra_routes={f"{REPO}/compare/{first_entry}...{PR_HEAD}": {"status": "diverged"}})]:
            with self.subTest(paths=api.responses.keys()):
                names, _ = passed(environ, api)
                self.assertEqual(names, [])

    def test_a_head_that_does_not_contain_the_queues_base_runs_everything(self):
        for status in ["behind", "diverged", None]:
            with self.subTest(status=status):
                names, output = passed(MERGE_GROUP, queue_entry(compare=status))
                self.assertEqual(names, [])
                self.assertIn("does not contain the queue's base", output)

    def test_the_head_being_the_base_counts(self):
        names, _ = passed(MERGE_GROUP, queue_entry(compare="identical"))
        self.assertIn("iOS tests", names)

    def test_a_queue_commit_without_exactly_one_parent_runs_everything(self):
        for parents in [(), (PARENT_SHA, GRANDPARENT_SHA)]:
            with self.subTest(parents=parents):
                names, _ = passed(MERGE_GROUP, queue_entry(parents=parents))
                self.assertEqual(names, [])

    def test_a_pull_request_run_that_failed_or_is_still_running_runs_everything(self):
        for other in [pr_run(conclusion="failure"),
                      pr_run(conclusion="cancelled"),
                      pr_run(conclusion=None, status="in_progress"),
                      pr_run(conclusion=None, status="queued"),
                      pr_run(conclusion=None, status="completed"),
                      run(head_sha=OTHER_SHA, event="pull_request"),
                      run(head_sha=PR_HEAD, event="merge_group"),
                      run(head_sha=PR_HEAD, event="push"),
                      "not a run"]:
            with self.subTest(run=other):
                api = queue_entry(pr_runs=[other])
                names, output = passed(MERGE_GROUP, api)
                self.assertEqual(names, [])
                self.assertIn("has not passed", output)
                self.assertNotIn(jobs_path(), api.paths)

    def test_a_newer_run_that_failed_or_is_still_going_beats_an_older_success(self):
        for newer in [pr_run(run_id=PR_RUN + 5, conclusion="failure"),
                      pr_run(run_id=PR_RUN + 5, conclusion=None, status="in_progress")]:
            with self.subTest(newer=newer):
                api = queue_entry(pr_runs=[pr_run(), newer])
                names, _ = passed(MERGE_GROUP, api)
                self.assertEqual(names, [])
                self.assertNotIn(jobs_path(), api.paths)

    def test_the_newest_run_is_the_one_read_when_it_passed(self):
        newest = PR_RUN + 5
        api = queue_entry(pr_runs=[pr_run(run_id=PR_RUN - 5, conclusion="failure"), pr_run(),
                                   pr_run(run_id=newest)],
                          extra_routes={jobs_path(newest): {"total_count": 1, "jobs": [job("iOS tests")]}})
        names, _ = passed(MERGE_GROUP, api)
        self.assertEqual(names, ["iOS tests"])

    def test_a_run_that_merged_the_head_with_a_base_it_does_not_contain_runs_everything(self):
        # The pull request targeted a support branch when the run started, so
        # the run tested the head merged with that branch's files.
        for status in ["behind", "diverged", None]:
            with self.subTest(status=status):
                api = queue_entry(extra_routes={f"{REPO}/compare/{RUN_BASE}...{PR_HEAD}": {"status": status}})
                names, output = passed(MERGE_GROUP, api)
                self.assertEqual(names, [])
                self.assertIn("does not contain", output)
                self.assertNotIn(jobs_path(), api.paths)

    def test_a_run_that_records_no_base_for_the_pull_request_runs_everything(self):
        for newest in [pr_run(base=None), pr_run(number=PR_NUMBER + 1),
                       {**pr_run(), "pull_requests": None},
                       {**pr_run(), "pull_requests": [{"number": PR_NUMBER, "base": {"sha": "x"}}]}]:
            with self.subTest(newest=newest):
                api = queue_entry(pr_runs=[newest])
                names, output = passed(MERGE_GROUP, api)
                self.assertEqual(names, [])
                self.assertIn("records no base", output)

    def test_jobs_are_read_page_by_page(self):
        first = [job(f"Fixture tests (F{i})") for i in range(100)]
        api = queue_entry(jobs=first, extra_routes={
            jobs_path(): {"total_count": 101, "jobs": first},
            jobs_path(page=2): {"total_count": 101, "jobs": [job("iOS tests")]},
        })
        names, _ = passed(MERGE_GROUP, api)
        self.assertEqual(len(names), 101)
        self.assertIn("iOS tests", names)

    def test_other_events_and_refs_never_look_anything_up(self):
        for changes in [
            {"GITHUB_EVENT_NAME": "push"},
            {"GITHUB_EVENT_NAME": "pull_request", "GITHUB_REF": "refs/pull/639/merge"},
            {"GITHUB_EVENT_NAME": "schedule"},
            {"GITHUB_EVENT_NAME": "workflow_dispatch"},
            {"GITHUB_EVENT_NAME": ""},
        ]:
            with self.subTest(changes=changes):
                api = queue_entry()
                names, _ = passed({**MERGE_GROUP, **changes}, api)
                self.assertEqual(names, [])
                self.assertEqual(api.paths, [])

    def test_bad_inputs_run_everything_with_a_warning(self):
        for changes in [
            {"GITHUB_REF": "refs/heads/gh-readonly-queue/support/5.x/pr-639-" + PARENT_SHA},
            {"GITHUB_REF": "refs/heads/gh-readonly-queue/main/pr-639-x"},
            {"GITHUB_REF": "refs/heads/gh-readonly-queue/main/pr-0-" + PARENT_SHA},
            {"GITHUB_REF": "refs/heads/main"},
            {"GITHUB_SHA": "6e88c33a"},
            {"GITHUB_REPOSITORY": "cucumberswift"},
            {"GITHUB_WORKFLOW_REF": ""},
        ]:
            with self.subTest(changes=changes):
                api = queue_entry()
                names, output = passed({**MERGE_GROUP, **changes}, api)
                self.assertEqual(names, [])
                self.assertIn("::warning::Running the full CI", output)
                self.assertEqual(api.paths, [])

    def test_lookup_failures_run_everything_with_a_warning(self):
        for routes in [
            {f"{REPO}/pulls/{PR_NUMBER}": {"head": {}}},
            {f"{REPO}/git/commits/{SHA}": {"parents": []}},
            {f"{REPO}/git/commits/{PR_HEAD}": None},
            {pr_runs_path(): {"workflow_runs": None}},
            {jobs_path(): {"jobs": "x"}},
            {jobs_path(): {"total_count": 600, "jobs": [job("iOS tests")] * 100}},
        ]:
            with self.subTest(routes=routes):
                api = queue_entry(extra_routes=routes)
                for page in range(2, queue_checked.MAX_JOB_PAGES + 1):
                    api.responses.setdefault(jobs_path(page=page), {"total_count": 600, "jobs": [job("x")] * 100})
                names, output = passed(MERGE_GROUP, api)
                self.assertEqual(names, [])
                self.assertIn("::warning::Running the full CI", output)

    def test_an_api_failure_runs_everything_with_a_warning(self):
        names, output = passed(MERGE_GROUP, FakeApi(error="HTTP 403"))
        self.assertEqual(names, [])
        self.assertIn("HTTP 403", output)

    def test_a_merge_group_run_is_never_queue_checked(self):
        api = queue_entry()
        result, _ = decide(MERGE_GROUP, api)
        self.assertFalse(result)
        self.assertEqual(api.paths, [])


class NotAPushToMainTests(unittest.TestCase):
    def test_other_events_and_branches_never_look_anything_up(self):
        for changes in [
            {"GITHUB_EVENT_NAME": "pull_request", "GITHUB_REF": "refs/pull/380/merge"},
            {"GITHUB_EVENT_NAME": "merge_group", "GITHUB_REF": "refs/heads/gh-readonly-queue/main/pr-380-x"},
            {"GITHUB_EVENT_NAME": "schedule"},
            {"GITHUB_EVENT_NAME": "workflow_dispatch"},
            {"GITHUB_REF": "refs/heads/support/5.x"},
            {"GITHUB_REF": "refs/tags/6.4.0"},
            {"GITHUB_EVENT_NAME": ""},
        ]:
            with self.subTest(changes=changes):
                api = FakeApi({"workflow_runs": [run()]})
                result, _ = decide({**PUSH_TO_MAIN, **changes}, api)
                self.assertFalse(result)
                self.assertEqual(api.paths, [])


class ErrorTests(unittest.TestCase):
    def test_bad_inputs_run_everything_with_a_warning(self):
        for changes in [
            {"GITHUB_SHA": "6e88c33a"},
            {"GITHUB_SHA": SHA + "&event=push"},
            {"GITHUB_REPOSITORY": "cucumberswift"},
            {"GITHUB_REPOSITORY": "cucumberswift/CucumberSwift/actions"},
            {"GITHUB_WORKFLOW_REF": ""},
        ]:
            with self.subTest(changes=changes):
                api = FakeApi({"workflow_runs": [run()]})
                result, output = decide({**PUSH_TO_MAIN, **changes}, api)
                self.assertFalse(result)
                self.assertIn("::warning::Running the full CI", output)
                self.assertEqual(api.paths, [])

    def test_an_api_failure_runs_everything_with_a_warning(self):
        result, output = decide(PUSH_TO_MAIN, FakeApi(error="HTTP 403"))
        self.assertFalse(result)
        self.assertIn("::warning::Running the full CI", output)
        self.assertIn("HTTP 403", output)

    def test_an_unexpected_response_runs_everything(self):
        for response in [None, [], {}, {"workflow_runs": None}, {"workflow_runs": "x"}]:
            with self.subTest(response=response):
                result, output = decide(PUSH_TO_MAIN, FakeApi(response))
                self.assertFalse(result)
                self.assertIn("::warning::", output)

    def test_gh_failing_or_printing_no_json_is_a_lookup_error(self):
        failed = mock.Mock(returncode=1, stdout="", stderr="gh: Not Found (HTTP 404)")
        garbage = mock.Mock(returncode=0, stdout="not json", stderr="")
        for completed in [failed, garbage]:
            with self.subTest(stdout=completed.stdout), \
                    mock.patch.object(queue_checked.subprocess, "run", return_value=completed), \
                    self.assertRaises(queue_checked.QueueLookupError):
                queue_checked.gh_api("repos/x/y")


class MainTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.output = os.path.join(directory.name, "output")

    def main(self, environ, checked):
        with mock.patch.dict(os.environ, environ, clear=True), \
                mock.patch.object(queue_checked, "decide", return_value=checked), \
                redirect_stdout(io.StringIO()):
            return queue_checked.main()

    def test_writes_true_when_checked_and_false_otherwise(self):
        for checked, written in [(queue_checked.QUEUE, "queue_checked=true\nversion_commit=false\npr_passed=[]\n"),
                                 (queue_checked.VERSION, "queue_checked=true\nversion_commit=true\npr_passed=[]\n"),
                                 (queue_checked.NOT_CHECKED, "queue_checked=false\nversion_commit=false\npr_passed=[]\n")]:
            with self.subTest(checked=checked):
                if os.path.exists(self.output):
                    os.remove(self.output)
                self.assertEqual(self.main({"GITHUB_OUTPUT": self.output}, checked), 0)
                with open(self.output, encoding="utf-8") as handle:
                    self.assertEqual(handle.read(), written)

    def test_writes_the_jobs_the_pull_request_passed_as_one_json_line(self):
        names = ["iOS tests", "Fixture tests (SwiftTestingPackage)", 'A "quoted" name']
        with mock.patch.object(queue_checked, "pull_request_passed", return_value=names):
            self.assertEqual(self.main({"GITHUB_OUTPUT": self.output}, queue_checked.NOT_CHECKED), 0)
        with open(self.output, encoding="utf-8") as handle:
            lines = handle.read().splitlines()
        self.assertEqual(len(lines), 3)
        self.assertEqual(json.loads(lines[2].removeprefix("pr_passed=")), names)

    def test_no_output_file_fails(self):
        self.assertEqual(self.main({}, True), 1)


if __name__ == "__main__":
    unittest.main()
