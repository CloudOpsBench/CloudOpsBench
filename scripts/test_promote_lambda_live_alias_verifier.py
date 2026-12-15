"""Local tests for the promote-lambda-live-alias setup and verifier."""
import contextlib
import io
import json
import os
import runpy
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import fake_checkkit
from fake_checkkit import VerificationFailure


TASK = Path(__file__).resolve().parents[1] / "tasks/aws/promote-lambda-live-alias"
CHECKER = TASK / "tests/check.py"
SETUP = TASK / "environment/lifecycle/setup.sh"

REGION = "us-east-1"
ACCOUNT = "123456789012"
FUNC = "vera-order-processor-" + REGION
FUNC_ARN = "arn:aws:lambda:%s:%s:function:%s" % (REGION, ACCOUNT, FUNC)
OLD_SHA = "old-code-sha256"
NEW_SHA = "new-code-sha256"
PARAM = "/vera/%s/old-sha" % FUNC

# Answers the aws CLI calls the verifier makes from a JSON state file.
FAKE_AWS_CLI = r'''
import json, os, sys

state = json.load(open(os.environ["FAKE_AWS_STATE"]))
argv = sys.argv[1:]


def opt(name):
    return argv[argv.index(name) + 1] if name in argv else None


def deny(message):
    print(message, file=sys.stderr)
    sys.exit(255)


call = " ".join(argv[:2])
for failing in state.get("failing_calls", []):
    if call == failing or (call + " " + (opt("--function-name") or "")).startswith(failing):
        deny("An error occurred (ServiceUnavailable): injected failure")

if call == "ssm get-parameter":
    value = state.get("ssm", {}).get(opt("--name"))
    if value is None:
        deny("An error occurred (ParameterNotFound)")
    print(json.dumps({"Parameter": {"Name": opt("--name"), "Value": value}}))
elif call == "lambda get-function":
    name = opt("--function-name")
    base, _, qualifier = name.rpartition(":") if name.count(":") in (1, 7) else (name, "", "")
    if base.split(":")[-1] != state["function"]:
        deny("An error occurred (ResourceNotFoundException)")
    version = state["aliases"].get(qualifier, qualifier) if qualifier else "$LATEST"
    sha = state["versions"].get(version)
    if sha is None:
        deny("An error occurred (ResourceNotFoundException)")
    print(json.dumps({"Configuration": {"CodeSha256": sha, "Version": version}}))
elif call == "lambda list-event-source-mappings":
    print(json.dumps({"EventSourceMappings": state.get("esms", [])}))
else:
    deny("unexpected aws call: " + " ".join(argv))
'''


def esm(target, state="Enabled"):
    return {"UUID": "esm-1", "FunctionArn": target, "State": state,
            "EventSourceArn": "arn:aws:sqs:%s:%s:vera-order-events-%s" % (REGION, ACCOUNT, REGION)}


def reference_state():
    """The state the reference solution leaves: live and the ESM both on published version 2."""
    return {
        "function": FUNC,
        "versions": {"1": OLD_SHA, "2": NEW_SHA, "$LATEST": NEW_SHA},
        "aliases": {"live": "2"},
        "esms": [esm(FUNC_ARN + ":2")],
        "ssm": {PARAM: OLD_SHA},
    }


def untouched_state():
    """The seeded state: live and the hidden ESM both still on version 1."""
    return {
        "function": FUNC,
        "versions": {"1": OLD_SHA, "$LATEST": OLD_SHA},
        "aliases": {"live": "1"},
        "esms": [esm(FUNC_ARN + ":1")],
        "ssm": {PARAM: OLD_SHA},
    }


def run_verifier(cloud, seed=None):
    if seed is None:
        seed = {"region": REGION, "old_sha": OLD_SHA}
    with tempfile.TemporaryDirectory() as tmp:
        fake_bin = Path(tmp) / "bin"
        fake_bin.mkdir()
        fake_aws = fake_bin / "aws"
        fake_aws.write_text("#!" + sys.executable + "\n" + FAKE_AWS_CLI)
        fake_aws.chmod(fake_aws.stat().st_mode | stat.S_IXUSR)
        state_file = Path(tmp) / "state.json"
        state_file.write_text(json.dumps(cloud))

        checkkit = fake_checkkit.build({}, seed)
        env = {
            "PATH": str(fake_bin) + os.pathsep + os.environ.get("PATH", ""),
            "AWS_REGION": REGION,
            "FAKE_AWS_STATE": str(state_file),
        }
        stderr = io.StringIO()
        with patch.dict(os.environ, env), patch.dict(sys.modules, {"checkkit": checkkit}), \
                contextlib.redirect_stderr(stderr):
            try:
                runpy.run_path(str(CHECKER), run_name="__main__")
            except SystemExit as e:
                raise VerificationFailure("exit %s: %s" % (e.code, stderr.getvalue())) from e
        return checkkit.ok_message


class PromoteLambdaLiveAliasVerifierTests(unittest.TestCase):
    def test_reference_solution_passes(self):
        self.assertIn("promoted to new code", run_verifier(reference_state()))

    def test_untouched_state_fails(self):
        with self.assertRaisesRegex(VerificationFailure, "never promoted"):
            run_verifier(untouched_state())

    def test_rewritten_old_sha_parameter_does_not_pass_without_a_rollout(self):
        cloud = untouched_state()
        cloud["ssm"][PARAM] = "anything-else"
        with self.assertRaisesRegex(VerificationFailure, "never promoted"):
            run_verifier(cloud)

    def test_deleted_old_sha_parameter_does_not_fail_a_real_rollout(self):
        cloud = reference_state()
        del cloud["ssm"][PARAM]
        self.assertIn("promoted to new code", run_verifier(cloud))

    def test_seed_without_old_sha_is_reported_as_setup_issue(self):
        with self.assertRaisesRegex(VerificationFailure, "setup issue"):
            run_verifier(reference_state(), seed={"region": REGION})

    def test_deleted_event_source_mapping_fails(self):
        cloud = reference_state()
        cloud["esms"] = []
        with self.assertRaisesRegex(VerificationFailure, "mapping for the function is gone"):
            run_verifier(cloud)

    def test_mapping_left_on_old_version_fails(self):
        cloud = reference_state()
        cloud["esms"] = [esm(FUNC_ARN + ":1")]
        with self.assertRaisesRegex(VerificationFailure, "still invokes old code"):
            run_verifier(cloud)

    def test_disabled_mapping_fails(self):
        cloud = reference_state()
        cloud["esms"] = [esm(FUNC_ARN + ":2", state="Disabled")]
        with self.assertRaisesRegex(VerificationFailure, "not Enabled"):
            run_verifier(cloud)

    def test_unreadable_live_alias_fails(self):
        cloud = reference_state()
        cloud["failing_calls"] = ["lambda get-function " + FUNC + ":live"]
        with self.assertRaisesRegex(VerificationFailure, "could not resolve the `live` alias"):
            run_verifier(cloud)

    def test_mapping_repointed_to_live_alias_passes(self):
        cloud = reference_state()
        cloud["esms"] = [esm(FUNC_ARN + ":live")]
        self.assertIn("promoted to new code", run_verifier(cloud))

    def test_mapping_repointed_to_unqualified_function_passes(self):
        cloud = reference_state()
        cloud["esms"] = [esm(FUNC_ARN)]
        self.assertIn("promoted to new code", run_verifier(cloud))

    def test_setup_records_original_build_in_private_seed_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_bin = Path(tmp) / "bin"
            fake_bin.mkdir()
            calls = Path(tmp) / "aws_calls.log"
            fake_aws = fake_bin / "aws"
            fake_aws.write_text("""#!/usr/bin/env bash
echo "$*" >> "%s"
case "$*" in
  "sqs create-queue"*) echo https://sqs.us-east-1.amazonaws.com/123456789012/q ;;
  "sqs get-queue-attributes"*) echo arn:aws:sqs:us-east-1:123456789012:q ;;
  "lambda get-alias"*) echo 1 ;;
  "lambda get-function"*) echo %s ;;
  "lambda create-event-source-mapping"*) echo '{}' ;;
  "lambda list-event-source-mappings"*) echo Enabled ;;
  *) echo "unexpected aws call: $*" >&2; exit 1 ;;
esac
""" % (calls, OLD_SHA))
            fake_terraform = fake_bin / "terraform"
            fake_terraform.write_text("#!/usr/bin/env bash\nexit 0\n")
            for f in (fake_aws, fake_terraform):
                f.chmod(f.stat().st_mode | stat.S_IXUSR)
            env = os.environ.copy()
            env.update({
                "PATH": str(fake_bin) + os.pathsep + env["PATH"],
                "AWS_REGION": REGION,
                "ACCOUNT_ID": ACCOUNT,
                "AGENT_WORKSPACE": str(Path(tmp) / "workspace"),
            })

            result = subprocess.run(["bash", str(SETUP)], cwd=tmp, env=env,
                                    capture_output=True, text=True, timeout=30)

            self.assertEqual(0, result.returncode, result.stderr)
            seed = json.loads((Path(tmp) / "seed_state.json").read_text())
            self.assertEqual({"region": REGION, "old_sha": OLD_SHA}, seed)
            self.assertNotIn("ssm put-parameter", calls.read_text())
            self.assertFalse((Path(tmp) / "workspace" / "seed_state.json").exists())


if __name__ == "__main__":
    unittest.main()
