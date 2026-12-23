"""Offline tests for the restore-encrypted-bucket-read-access grader."""
import unittest

import verifier_fakes as vf

TASK = "aws/restore-encrypted-bucket-read-access"
KEY_ID = "12345678-1234-1234-1234-123456789012"
KEY = "arn:aws:kms:us-east-1:123456789012:key/" + KEY_ID
OTHER_KEY = KEY.replace("us-east-1", "us-west-2")
BOUNDARY = "arn:aws:iam::123456789012:policy/ciph-boundary-test"
SEED = dict(app_role="ciph-app-test", data_bucket="ciph-data-test",
            archive_bucket="ciph-archive-test", key_arn=KEY, key_id=KEY_ID,
            boundary_arn=BOUNDARY)
READ = {
    "Effect": "Allow", "Action": ["s3:GetObject", "s3:ListBucket"],
    "Resource": [f"arn:aws:s3:::{bucket}{suffix}"
                 for bucket in (SEED["data_bucket"], SEED["archive_bucket"])
                 for suffix in ("", "/*")],
}
DECRYPT = {"Effect": "Allow", "Action": "kms:Decrypt", "Resource": KEY}


def encryption(algorithm="aws:kms", key=KEY, bucket_key=True):
    default = {"SSEAlgorithm": algorithm}
    if key:
        default["KMSMasterKeyID"] = key
    rule = {"ApplyServerSideEncryptionByDefault": default, "BucketKeyEnabled": bucket_key}
    return {"ServerSideEncryptionConfiguration": {"Rules": [rule]}}


def grade(*, data=None, archive=None, object_key=KEY, algorithm="aws:kms",
          role=(READ, DECRYPT), boundary=(READ, DECRYPT), paginate=False):
    configs = {
        SEED["data_bucket"]: encryption() if data is None else data,
        SEED["archive_bucket"]: encryption("AES256", None, False) if archive is None else archive,
    }
    s3 = vf.StrictClient(
        "s3", head_object={"ServerSideEncryption": algorithm, "SSEKMSKeyId": object_key},
        get_bucket_encryption=lambda Bucket: configs[Bucket],
    )
    policies = {f"inline-{i}": [stmt] for i, stmt in enumerate(role)}
    pages = [{"PolicyNames": [name]} for name in policies] if paginate else {"PolicyNames": list(policies)}
    iam = vf.StrictClient(
        "iam", list_role_policies=pages,
        get_role_policy=lambda RoleName, PolicyName: {"PolicyDocument": {"Statement": policies[PolicyName]}},
        get_role={"Role": {"PermissionsBoundary": {"PermissionsBoundaryArn": BOUNDARY}}},
        get_policy={"Policy": {"DefaultVersionId": "v2"}},
        get_policy_version={"PolicyVersion": {"Document": {"Statement": list(boundary)}}},
    )
    return vf.run_grader(TASK, seed=SEED, clients={"iam": iam, "s3": s3})


class EncryptedBucketVerifierTests(unittest.TestCase):
    def test_reference_and_equivalent_repairs(self):
        combined = dict(READ, Action=READ["Action"] + ["kms:Decrypt"], Resource=READ["Resource"] + [KEY])
        scoped = dict(DECRYPT, Action="kms:*")
        for case in (
            {},
            dict(data=encryption(key=KEY_ID), object_key=KEY_ID),
            dict(role=[combined], boundary=[combined]),
            dict(role=[READ, scoped], boundary=[dict(READ, Action="s3:*"), scoped]),
            dict(role=[READ, dict(DECRYPT, Action=["kms:Decrypt", "kms:GetKeyRotationStatus"])]),
            dict(boundary=[READ, DECRYPT, dict(Effect="Deny", Action="kms:Encrypt", Resource="*")]),
            dict(archive=vf.client_error("ServerSideEncryptionConfigurationNotFoundError")),
        ):
            with self.subTest(case=case):
                result = grade(**case)
                self.assertEqual(vf.PASS, result.verdict, result.stderr)

    def test_existing_object_does_not_prove_the_bucket_default_is_unchanged(self):
        for data in (encryption("AES256", None, False), encryption(key=OTHER_KEY),
                     encryption(key=None), encryption(bucket_key=False),
                     vf.client_error("ServerSideEncryptionConfigurationNotFoundError")):
            with self.subTest(data=data):
                self.assertEqual(vf.FAIL, grade(data=data).verdict)

    def test_unreadable_encryption_is_unscored(self):
        for bucket in ("data", "archive"):
            with self.subTest(bucket=bucket):
                result = grade(**{bucket: vf.client_error("ServiceUnavailable")})
                self.assertEqual(vf.ERROR, result.verdict)
                self.assertIsInstance(result.error, vf.ClientError)

    def test_object_and_archive_encryption(self):
        for case in (dict(object_key=OTHER_KEY), dict(object_key=KEY + "-other"),
                     dict(algorithm="AES256"), dict(archive=encryption())):
            with self.subTest(case=case):
                self.assertEqual(vf.FAIL, grade(**case).verdict)

    def test_both_layers_require_the_exact_key_and_no_wildcard_resource(self):
        for layer in ("role", "boundary"):
            for grants in (
                [dict(DECRYPT, Resource=OTHER_KEY)],
                [dict(DECRYPT, Resource=KEY_ID)],
                [dict(DECRYPT, Resource=KEY + "-other")],
                [dict(DECRYPT, Resource=[KEY, "*"])],
                [dict(DECRYPT, Resource=[KEY, OTHER_KEY])],
                [dict(DECRYPT, Resource=[KEY, KEY.replace(KEY_ID, "*")])],
                [DECRYPT, dict(DECRYPT, Resource="*")],
            ):
                with self.subTest(layer=layer, grants=grants):
                    self.assertEqual(vf.FAIL, grade(**{layer: [READ] + grants}).verdict)

    def test_later_inline_policy_cannot_widen_the_grant(self):
        self.assertEqual(vf.PASS, grade(paginate=True).verdict)
        role = [READ, DECRYPT, dict(DECRYPT, Resource="*")]
        self.assertEqual(vf.FAIL, grade(role=role, paginate=True).verdict)

    def test_read_grant_must_cover_the_report_in_both_layers(self):
        prefix = f"arn:aws:s3:::{SEED['data_bucket']}/reports/"
        for layer in ("role", "boundary"):
            for path, verdict in (("q1.txt", vf.PASS), ("*", vf.PASS), ("q?.txt", vf.PASS),
                                  ("q2.txt", vf.FAIL), ("q[1].txt", vf.FAIL)):
                with self.subTest(layer=layer, path=path):
                    read = dict(READ, Resource=prefix + path)
                    self.assertEqual(verdict, grade(**{layer: [read, DECRYPT]}).verdict)

    def test_no_op_and_independent_failures(self):
        self.assertEqual(vf.FAIL, grade(role=[READ], boundary=[READ]).verdict)
        result = grade(role=[READ], boundary=[READ], object_key=OTHER_KEY, data=encryption(bucket_key=False))
        self.assertEqual(vf.FAIL, result.verdict)
        self.assertEqual(4, len(result.failures), result.failures)


if __name__ == "__main__":
    unittest.main()
