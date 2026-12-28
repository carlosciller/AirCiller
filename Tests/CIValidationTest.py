"""CI policy regressions. No build, network, credentials or Apple TV required."""
import hashlib
import importlib.util
import io
import json
import os
import sys
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("ci_validation", ROOT / "Scripts/ci_validation.py")
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


class ValidationTests(unittest.TestCase):
    def test_documentation_allowlist(self):
        for path in ["TESTING.md", "Docs/NEW.md", ".agents/skills/a/SKILL.md"]:
            self.assertTrue(policy.docs_only([path]))
        for path in ["Sources/App.swift", "Docs/tool.py", "new.md", "Info.plist",
                     "requirements.lock", "Distribution/ReleaseNotes/1.md",
                     ".github/workflows/ci.yml", "build.sh", ".node-version",
                     "PrivateRemote/relay.mjs", "PrivateRemote/Lifecycle.swift"]:
            self.assertFalse(policy.docs_only(["TESTING.md", path]))
        self.assertFalse(policy.docs_only([]))

    def test_identity_changes_invalidate(self):
        inputs = {"tree": "abc", "runner": "macos-26", "image": "1", "node": "v24.19.0",
                  "os": "macOS", "architecture": "arm64", "python": "3", "xcode": "26",
                  "swift": "6", "schema": 1}
        for key in inputs:
            self.assertNotEqual(policy.artifact_name(inputs),
                                policy.artifact_name(dict(inputs, **{key: "different"})))

    def evidence(self):
        inputs = {"tree": "abc"}
        run = {"id": 1, "status": "completed", "conclusion": "success",
               "path": ".github/workflows/ci.yml", "event": "pull_request",
               "head_repository": {"full_name": "owner/repo"},
               "head_commit": {"tree_id": "abc"}}
        artifact = {"expired": False, "name": policy.artifact_name(inputs)}
        proof = {"inputs": inputs, "run_id": "1", "kind": "full"}
        return inputs, run, artifact, proof

    def test_only_successful_matching_full_evidence(self):
        inputs, run, artifact, proof = self.evidence()
        accepts = lambda: policy.accepted_proof(run, artifact, proof, inputs, "owner/repo", "2")
        self.assertTrue(accepts())
        for field, value in [("conclusion", "failure"), ("conclusion", "cancelled"),
                             ("status", "in_progress"), ("path", "other.yml"),
                             ("event", "workflow_dispatch"), ("id", 2),
                             ("head_commit", {"tree_id": "forged"}),
                             ("head_repository", {"full_name": "fork/repo"})]:
            with patch.dict(run, {field: value}):
                self.assertFalse(accepts(), (field, value))
        for replacement in [{"inputs": inputs, "run_id": "1", "kind": "reuse"},
                            {"inputs": {"tree": "changed"}, "run_id": "1", "kind": "full"},
                            {"inputs": inputs, "run_id": "3", "kind": "full"}]:
            self.assertFalse(policy.accepted_proof(run, artifact, replacement, inputs, "owner/repo", "2"))
        with patch.dict(artifact, {"expired": True}):
            self.assertFalse(accepts())

    def test_missing_base_and_api_failure_fall_back_to_full(self):
        with tempfile.TemporaryDirectory() as temporary:
            original = Path.cwd()
            try:
                os.chdir(temporary)
                Path("event.json").write_text("{}")
                environment = {"GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/tags/v1",
                               "GITHUB_EVENT_PATH": "event.json", "GITHUB_OUTPUT": "out",
                               "GITHUB_STEP_SUMMARY": "summary"}
                with patch.dict(os.environ, environment), patch.object(policy, "identity", return_value={"tree": "abc"}), \
                        patch.object(policy, "reusable", side_effect=ValueError("bad evidence")), \
                        patch.object(policy.sys, "argv", ["policy"]):
                    policy.main()
                self.assertIn("mode=full", Path("out").read_text())
            finally:
                os.chdir(original)

    def test_diff_includes_both_sides_of_a_rename_and_deletions(self):
        with patch.object(policy, "command", return_value=b"Docs/old.md\0Scripts/new.py\0") as command:
            self.assertFalse(policy.docs_only(policy.changed_paths("base")))
            self.assertIn("--no-renames", command.call_args.args)

    def full_evidence(self):
        inputs, run, artifact, proof = self.evidence()
        inputs["image"] = "released-image-1"
        run.update(html_url="https://github.com/owner/repo/actions/runs/1", head_sha="123", run_attempt=2)
        archive = io.BytesIO()
        with zipfile.ZipFile(archive, "w") as zipped:
            zipped.writestr("validation.json", json.dumps(proof))
        data = archive.getvalue()
        artifact.update(name=policy.artifact_name(inputs), id=4,
                        size_in_bytes=len(data), workflow_run={"id": 1, "head_sha": run["head_sha"]},
                        digest="sha256:" + hashlib.sha256(data).hexdigest())
        job = {"name": "build-and-test", "labels": ["macos-26"], "conclusion": "success",
               "steps": [{"name": step, "conclusion": "success"} for step in
                         ["Build and test", "Record successful full check", "Preserve full-check evidence"]]}
        return inputs, run, artifact, data, job

    def test_artifact_lookup_checks_run_source_and_archive(self):
        inputs, run, artifact, data, job = self.full_evidence()
        environment = {"GITHUB_REPOSITORY": "owner/repo", "GITHUB_RUN_ID": "2"}
        with patch.dict(os.environ, environment), patch.object(policy, "api", side_effect=[
            {"artifacts": [artifact]}, run, data, {"jobs": [job]}
        ]) as api:
            self.assertEqual(policy.reusable(inputs), run["html_url"])
            self.assertIn("/runs/1/attempts/2/jobs", api.call_args.args[0])
        for key, value in [("expired", True), ("size_in_bytes", policy.LIMIT + 1)]:
            with patch.dict(os.environ, environment), patch.dict(artifact, {key: value}), \
                    patch.object(policy, "api", return_value={"artifacts": [artifact]}) as api:
                self.assertIsNone(policy.reusable(inputs))
                self.assertEqual(api.call_count, 1)

    def test_partial_or_mismatched_results_never_qualify(self):
        inputs, run, artifact, data, job = self.full_evidence()
        environment = {"GITHUB_REPOSITORY": "owner/repo", "GITHUB_RUN_ID": "2"}
        for target, replacement in [
                (job, {"name": "plan"}), (job, {"labels": ["xcode-27"]}),
                (job, {"conclusion": "cancelled"}), (job, {"steps": job["steps"][:-1]}),
                (job["steps"][0], {"conclusion": "skipped"}),
                (run, {"head_sha": "other"}), (run, {"id": 3}),
                (artifact, {"digest": "sha256:wrong"}), (artifact, {"size_in_bytes": 1})]:
            with self.subTest(replacement=replacement), patch.dict(target, replacement), \
                    patch.dict(os.environ, environment), patch.object(policy, "api", side_effect=[
                        {"artifacts": [artifact]}, run, data, {"jobs": [job]}]):
                self.assertIsNone(policy.reusable(inputs))

    def test_stable_image_is_resolved_without_trusting_the_artifact(self):
        release = {"tag_name": "macos-26-arm64/20261215.0569", "draft": False, "prerelease": False,
                   "body": "- OS Version: macOS 26.7.3 (25G342)\r\n- Image Version: 20261215.0569.1\r\n"}
        with patch.object(policy, "api", return_value=[release]), \
                patch.object(policy, "command", return_value=b"abc\n") as git:
            inputs = policy.published_identity()
            git.assert_called_once_with("git", "rev-parse", "HEAD^{tree}")
            self.assertEqual(inputs["tree"], "abc")
            self.assertEqual(inputs["image"], "20261215.0569.1")
            self.assertEqual(inputs["os"], "ProductName:\t\tmacOS\nProductVersion:\t\t26.7.3\nBuildVersion:\t\t25G342")
            self.assertEqual(inputs["node"], "v" + (ROOT / ".node-version").read_text().strip())
            self.assertEqual(inputs["architecture"], "arm64")
            self.assertEqual(inputs["runner"], "macos-26")
            self.assertTrue(all(inputs[name] for name in ("swift", "xcode", "python")))
        for invalid in [{"prerelease": True}, {"draft": True}, {"body": ""},
                        {"body": release["body"] * 2}, {"tag_name": "macos-26-arm64/20261228.0001"}]:
            with self.subTest(invalid=invalid), \
                    patch.object(policy, "api", return_value=[dict(release, **invalid), release]):
                self.assertIsNone(policy.published_identity())
        with patch.object(policy, "api", return_value=[dict(release, tag_name="macos-26/20261215.0569")]):
            self.assertIsNone(policy.published_identity())

    def test_only_promotions_can_use_the_linux_proof(self):
        for event, ref, doc, expected in [
                ("pull_request", "refs/pull/42/merge", False, "mac"),
                ("pull_request", "refs/pull/42/merge", True, "docs"),
                ("workflow_dispatch", "refs/heads/main", False, "mac"),
                ("push", "refs/heads/main", False, "reuse"),
                ("push", "refs/heads/main", True, "docs"),
                ("push", "refs/tags/v1", False, "reuse"),
                ("push", "refs/heads/feature", False, "mac")]:
            with self.subTest(event=event, ref=ref, doc=doc), patch.dict(os.environ, GITHUB_REF=ref), \
                    patch.object(policy, "documentation_change", return_value=doc), \
                    patch.object(policy, "published_identity", return_value={"tree": "abc"}), \
                    patch.object(policy, "reusable", return_value="verified") as lookup:
                self.assertEqual(policy.plan(event), (expected, "verified" if expected == "reuse" else ""))
                self.assertEqual(lookup.call_count, int(expected == "reuse"))

    def test_linux_fallback_needs_a_mac(self):
        with patch.dict(os.environ, GITHUB_REF="refs/tags/v1"), \
                patch.object(policy, "documentation_change", return_value=False), \
                patch.object(policy, "published_identity", return_value=None) as image, \
                patch.object(policy, "reusable", return_value=None) as lookup:
            self.assertEqual(policy.plan("push"), ("mac", ""))
            lookup.assert_not_called()
            image.return_value = {"tree": "abc"}
            self.assertEqual(policy.plan("push"), ("mac", ""))
            for failure in [OSError(), ValueError(), zipfile.BadZipFile(), KeyError()]:
                lookup.side_effect = failure
                self.assertEqual(policy.plan("push"), ("full", ""))

    def test_linux_handoff_cannot_promote_another_repository_or_its_own_run(self):
        with tempfile.TemporaryDirectory() as temporary:
            summary = Path(temporary) / "summary"
            out = Path(temporary) / "out"
            environment = dict(GITHUB_REPOSITORY="owner/repo", GITHUB_RUN_ID="2",
                               GITHUB_EVENT_NAME="push", GITHUB_REF="refs/tags/v1",
                               GITHUB_OUTPUT=str(out), GITHUB_STEP_SUMMARY=str(summary),
                               CI_ROUTE="reuse", CI_PREVIOUS="https://github.com/owner/repo/actions/runs/1")
            with patch.dict(os.environ, environment), patch.object(policy.sys, "argv", ["policy"]), \
                    patch.object(policy, "identity") as mac:
                policy.main()
                mac.assert_not_called()
                self.assertEqual(out.read_text(), "mode=reuse\n")
                self.assertIn(environment["CI_PREVIOUS"], summary.read_text())
                for change in [{"CI_PREVIOUS": ""}, {"CI_PREVIOUS": "https://github.com/fork/repo/actions/runs/1"},
                               {"GITHUB_RUN_ID": "1"}, {"GITHUB_EVENT_NAME": "workflow_dispatch"},
                               {"CI_ROUTE": "docs"}, {"CI_ROUTE": "unknown"}]:
                    with patch.dict(os.environ, change), self.assertRaises(ValueError):
                        policy.main()
                self.assertEqual(out.read_text(), "mode=reuse\n")

    def test_documentation_and_manual_modes(self):
        for event, paths, expected in [
            ("pull_request", ["TESTING.md"], "docs"),
            ("pull_request", ["TESTING.md", "Sources/App.swift"], "full"),
            ("workflow_dispatch", ["TESTING.md"], "full"),
        ]:
            with self.subTest(event=event, paths=paths), tempfile.TemporaryDirectory() as temporary:
                original = Path.cwd()
                try:
                    os.chdir(temporary)
                    payload = {"pull_request": {"base": {"sha": "base"}}} if event == "pull_request" else {}
                    Path("event.json").write_text(json.dumps(payload))
                    environment = {"GITHUB_EVENT_NAME": event, "GITHUB_REF": "refs/pull/1/merge",
                                   "GITHUB_EVENT_PATH": "event.json", "GITHUB_OUTPUT": "out",
                                   "GITHUB_STEP_SUMMARY": "summary"}
                    with patch.dict(os.environ, environment), \
                            patch.object(policy, "changed_paths", return_value=paths), \
                            patch.object(policy, "command", return_value=b""), \
                            patch.object(policy, "identity", return_value={"tree": "abc"}), \
                            patch.object(policy, "reusable", return_value=None) as reusable, \
                            patch.object(policy.sys, "argv", ["policy"]):
                        policy.main()
                    self.assertIn(f"mode={expected}", Path("out").read_text())
                    if event == "workflow_dispatch" or expected == "docs":
                        reusable.assert_not_called()
                finally:
                    os.chdir(original)


if __name__ == "__main__":
    unittest.main()
