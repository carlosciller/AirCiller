"""Select CI work and reuse only successful, identical full-check evidence.

Uses GitHub's read-only API through gh. Missing or invalid evidence means a full
check, never acceptance. No media, device access, secrets or app artifacts.
"""
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import zipfile

DOC_FILES = frozenset({
    "AGENTS.md", "README.md", "CHANGELOG.md", "CONTRIBUTING.md",
    "TESTING.md", "DISTRIBUTION.md", "ROADMAP.md", "SECURITY.md",
    "CODE_OF_CONDUCT.md",
    "ARCHITECTURE.md", "COMPATIBILITY.md", "PRIVACY.md",
})
LIMIT = 65536
PROOF_ERRORS = (subprocess.SubprocessError, ValueError, KeyError, TypeError, AttributeError,
                zipfile.BadZipFile, OSError, EOFError, RuntimeError)


def command(*args):
    return subprocess.check_output(args, timeout=30)


def docs_only(paths):
    # Explicit prose locations only. New scripts, assets, release notes,
    # renames to code and unknown paths require the full gate.
    return bool(paths) and all(
        path in DOC_FILES or (
            path.endswith(".md") and path.startswith(("Docs/", ".agents/"))
        ) for path in paths
    )


def changed_paths(base):
    return command("git", "diff", "--no-renames", "--name-only", "-z",
                   base, "HEAD").decode().strip("\0").split("\0")


def identity():
    return {
        "schema": 1,
        "tree": command("git", "rev-parse", "HEAD^{tree}").decode().strip(),
        "runner": os.environ["CI_RUNNER"],
        "image": os.environ.get("ImageVersion", "unknown"),
        "os": command("sw_vers").decode().strip(),
        "xcode": command("xcodebuild", "-version").decode().strip(),
        "swift": command("xcrun", "swiftc", "--version").decode().strip(),
        "python": sys.version,
        "node": command("node", "--version").decode().strip(),
        "architecture": command("uname", "-m").decode().strip(),
    }


def artifact_name(inputs):
    digest = hashlib.sha256(json.dumps(inputs, sort_keys=True).encode()).hexdigest()
    return "full-check-" + digest


def api(path, binary=False):
    data = command("gh", "api", path)
    return data if binary else json.loads(data)


def published_identity():
    """Resolve the stable arm64 image independently of any candidate artifact."""
    images = "repos/actions/runner-images"
    prefix = "macos-26-arm64/"
    releases = [r for r in api(f"{images}/releases?per_page=30")
                if r["tag_name"].startswith(prefix)]
    release = max(releases, key=lambda r: r["tag_name"], default=None)
    if not release or release["prerelease"] is not False or release["draft"] is not False:
        return None
    body = release["body"].replace("\r", "")
    versions = re.findall(r"^- Image Version: (\d{8}\.\d+\.\d+)$", body, re.M)
    systems = re.findall(r"^- OS Version: macOS (26\.[\d.]+) \((\w+)\)$", body, re.M)
    if (len(versions) != 1 or len(systems) != 1
            or release["tag_name"] != prefix + versions[0].rsplit(".", 1)[0]):
        return None
    version, build = systems[0]
    tools = json.loads(Path(".github/macos-toolchain.json").read_text())
    return {
        "schema": 1,
        "tree": command("git", "rev-parse", "HEAD^{tree}").decode().strip(),
        "runner": "macos-26",
        "image": versions[0],
        "os": f"ProductName:\t\tmacOS\nProductVersion:\t\t{version}\nBuildVersion:\t\t{build}",
        "xcode": tools["xcode"],
        "swift": tools["swift"],
        "python": tools["python"],
        "node": "v" + Path(".node-version").read_text().strip(),
        "architecture": "arm64",
    }


def accepted_proof(run, artifact, proof, inputs, repository, current_run):
    return (
        str(run.get("id")) != str(current_run)
        and run.get("status") == "completed"
        and run.get("conclusion") == "success"
        and run.get("path") == ".github/workflows/ci.yml"
        and run.get("event") in {"push", "pull_request"}
        and run.get("head_repository", {}).get("full_name") == repository
        and run.get("head_commit", {}).get("tree_id") == inputs["tree"]
        and not artifact.get("expired", True)
        and artifact.get("name") == artifact_name(inputs)
        and proof == {"inputs": inputs, "run_id": str(run["id"]), "kind": "full"}
    )


def full_job(repository, run):
    # A successful docs/reuse job is not a full build, even on a rerun.
    jobs = api(f"repos/{repository}/actions/runs/{run['id']}/attempts/{run['run_attempt']}/jobs")["jobs"]
    required = {"Build and test", "Record successful full check", "Preserve full-check evidence"}
    return any(
        job["name"] == "build-and-test" and job["conclusion"] == "success"
        and job["labels"] == ["macos-26"]
        and required <= {s["name"] for s in job["steps"] if s["conclusion"] == "success"}
        for job in jobs
    )


def reusable(inputs):
    if inputs.get("image") in {None, "unknown", ""}:
        return None
    repository = os.environ["GITHUB_REPOSITORY"]
    name = artifact_name(inputs)
    artifacts = api(f"repos/{repository}/actions/artifacts?name={name}&per_page=5")
    for artifact in artifacts["artifacts"]:
        if artifact.get("expired", True) or not 0 < artifact.get("size_in_bytes", 0) <= LIMIT:
            continue
        run_id = artifact["workflow_run"]["id"]
        run = api(f"repos/{repository}/actions/runs/{run_id}")
        if run["id"] != run_id or run.get("conclusion") != "success" or run.get("status") != "completed":
            continue
        archive = api(f"repos/{repository}/actions/artifacts/{artifact['id']}/zip", True)
        if (len(archive) != artifact["size_in_bytes"]
                or artifact["digest"] != "sha256:" + hashlib.sha256(archive).hexdigest()
                or artifact["workflow_run"]["head_sha"] != run["head_sha"]):
            continue
        with zipfile.ZipFile(io.BytesIO(archive)) as zipped:
            if zipped.namelist() != ["validation.json"]:
                continue
            if zipped.getinfo("validation.json").file_size > LIMIT:
                continue
            proof = json.loads(zipped.read("validation.json"))
        if (accepted_proof(run, artifact, proof, inputs, repository, os.environ["GITHUB_RUN_ID"])
                and full_job(repository, run)):
            return f"https://github.com/{repository}/actions/runs/{run_id}"
    return None


def output(name, value):
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        stream.write(f"{name}={value}\n")


def documentation_change(event):
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    if event == "pull_request":
        base = payload["pull_request"]["base"]["sha"]
    elif event == "push" and os.environ["GITHUB_REF"] == "refs/heads/main":
        base = payload.get("before")
    else:
        return False
    if not base or base == "0" * 40:
        return False
    try:
        paths = changed_paths(base)
    except (subprocess.SubprocessError, UnicodeError):
        return False
    if not docs_only(paths):
        return False
    command("git", "diff", "--check", base, "HEAD")
    return True


def plan(event):
    """Choose a host before requesting an Apple silicon runner."""
    ref = os.environ["GITHUB_REF"]
    if documentation_change(event):
        return "docs", ""
    try:
        if event == "push" and (ref == "refs/heads/main" or ref.startswith("refs/tags/v")):
            expected = published_identity()
            previous = expected and reusable(expected)
            if previous:
                return "reuse", previous
    except PROOF_ERRORS:
        print("Cannot verify the promotion on Linux; require a full macOS check.")
        return "full", ""
    return "mac", ""


def main():
    if sys.argv[1:] == ["record"]:
        inputs = json.loads(Path(".build/ci-inputs.json").read_text())
        proof = {"inputs": inputs, "run_id": os.environ["GITHUB_RUN_ID"], "kind": "full"}
        Path(".build/validation.json").write_text(json.dumps(proof, sort_keys=True))
        return
    event = os.environ["GITHUB_EVENT_NAME"]
    if sys.argv[1:] == ["plan"]:
        route, previous = plan(event)
        output("route", route)
        output("previous", previous)
        return
    mode, reason = "full", "No matching successful evidence; run the full local suite."
    route = os.environ.get("CI_ROUTE")
    if route not in {None, "mac", "full", "reuse", "docs"}:
        raise ValueError("Invalid CI route")
    if route in {"docs", "reuse"} and event == "workflow_dispatch":
        raise ValueError("Manual checks always run on macOS")
    if route == "docs" and os.environ["GITHUB_REF"].startswith("refs/tags/"):
        raise ValueError("A tag needs full or reused macOS evidence")
    if route == "reuse":
        previous = os.environ["CI_PREVIOUS"]
        prefix = f"https://github.com/{os.environ['GITHUB_REPOSITORY']}/actions/runs/"
        source = previous.removeprefix(prefix)
        if (event != "push" or not previous.startswith(prefix) or not source.isdecimal()
                or source == os.environ["GITHUB_RUN_ID"]):
            raise ValueError("Invalid promotion evidence")
        mode, reason = "reuse", f"Identical full-check inputs: {previous}"
    elif route == "docs" or (route is None and documentation_change(event)):
        mode, reason = "docs", "Only allowlisted documentation changed."
    else:
        inputs = identity()
        Path(".build").mkdir(exist_ok=True)
        Path(".build/ci-inputs.json").write_text(json.dumps(inputs, sort_keys=True))
        output("artifact", artifact_name(inputs))
        if event != "workflow_dispatch" and route != "full":
            try:
                previous = reusable(inputs)
                if previous:
                    mode, reason = "reuse", f"Identical full-check inputs: {previous}"
            except PROOF_ERRORS:
                reason = "Evidence unavailable or invalid; run the full local suite."
    output("mode", mode)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as stream:
        stream.write(f"## Validation selection\n\nMode: **{mode}**\n\n{reason}\n")
    print(f"Validation: {mode}. {reason}")


if __name__ == "__main__":
    main()
