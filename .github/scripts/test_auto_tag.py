import io
import subprocess
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import MagicMock, patch
from urllib.error import HTTPError

import auto_tag

ROOT = Path(__file__).resolve().parents[2]
API = "https://pub.dev/api/packages"
PLUS = "requests_inspector_plus"
VIEWER = "requests_inspector_viewer"


def release_commands(package, version):
    tag = f"{package}-v{version}"
    return [
        ["flutter", "pub", "publish", "--dry-run"],
        ["git", "show-ref", "--verify", "--quiet", f"refs/tags/{tag}"],
        ["git", "tag", tag],
        ["git", "push", "origin", f"refs/tags/{tag}"],
    ]


class AutoTagTest(unittest.TestCase):
    def setUp(self):
        self.versions = {PLUS: "1.2.3", VIEWER: "0.1.0"}
        self.pubspec = patch.object(
            auto_tag.Path, "read_text", autospec=True,
            side_effect=lambda path: f"version: {self.versions[path.parent.name]}\n",
        ).start()
        self.run = patch.object(auto_tag.subprocess, "run").start()
        self.run.return_value.returncode = 1
        self.output = patch.object(auto_tag.subprocess, "check_output").start()
        # What pub.dev answers for each address; anything else is 404. By default
        # the version of plus is new, and the viewer is not on pub.dev at all.
        self.pub = {f"{API}/{PLUS}": 200}
        self.request = patch.object(auto_tag, "urlopen", side_effect=self.answer).start()
        self.addCleanup(patch.stopall)

    def answer(self, url, timeout):
        code = self.pub.get(url, 404)
        if code != 200:
            raise HTTPError(url, code, "No", {}, None)
        return MagicMock()

    def commands(self):
        return [call.args[0] for call in self.run.call_args_list]

    def main(self):
        with redirect_stdout(io.StringIO()) as printed:
            auto_tag.main()
        return printed.getvalue()

    def test_unpublished_version_is_validated_before_tagging_and_pushing(self):
        self.main()
        self.assertEqual(self.commands(), [
            ["git", "merge-base", "--is-ancestor", "HEAD", "origin/main"],
            *release_commands(PLUS, "1.2.3"),
        ])

    def test_package_folders_are_read_and_validated(self):
        self.main()
        plus, viewer = Path("packages", PLUS), Path("packages", VIEWER)
        self.assertEqual(
            [call.args[0] for call in self.pubspec.call_args_list],
            [plus / "pubspec.yaml", viewer / "pubspec.yaml"],
        )
        self.assertEqual(self.run.call_args_list[1].kwargs["cwd"], plus)
        self.assertTrue((ROOT / plus / "pubspec.yaml").is_file())
        self.assertTrue((ROOT / viewer / "pubspec.yaml").is_file())

    def test_already_published_version_is_skipped(self):
        self.pub[f"{API}/{PLUS}/versions/1.2.3"] = 200
        self.main()
        self.assertEqual(len(self.commands()), 1)

    def test_package_not_on_pub_dev_is_skipped_with_a_warning(self):
        printed = self.main()
        self.assertIn(f"::warning::{VIEWER} is not on pub.dev yet", printed)
        self.assertNotIn(f"refs/tags/{VIEWER}", str(self.commands()))

    def test_raised_viewer_is_validated_in_its_folder_and_tagged(self):
        self.pub[f"{API}/{PLUS}/versions/1.2.3"] = 200
        self.pub[f"{API}/{VIEWER}"] = 200
        self.versions[VIEWER] = "0.2.0"
        self.main()
        self.assertEqual(self.commands()[1:], release_commands(VIEWER, "0.2.0"))
        self.assertEqual(self.run.call_args_list[1].kwargs["cwd"], Path("packages", VIEWER))

    def test_both_raised_are_tagged_one_after_another(self):
        self.pub[f"{API}/{VIEWER}"] = 200
        self.main()
        self.assertEqual(
            self.commands()[1:],
            release_commands(PLUS, "1.2.3") + release_commands(VIEWER, "0.1.0"),
        )

    def test_prerelease_with_build_metadata_is_preserved(self):
        self.versions[PLUS] = "1.2.3-beta.1+2"
        self.main()
        self.assertEqual(
            self.request.call_args_list[0].args[0],
            f"{API}/{PLUS}/versions/1.2.3-beta.1%2B2",
        )
        self.assertEqual(self.commands()[-1], [
            "git", "push", "origin", f"refs/tags/{PLUS}-v1.2.3-beta.1+2"
        ])

    def test_pub_dev_outage_does_not_create_a_release(self):
        self.request.side_effect = HTTPError(API, 503, "Unavailable", {}, None)
        with self.assertRaises(HTTPError):
            self.main()
        self.assertEqual(len(self.commands()), 1)
        # The viewer was still asked about.
        self.assertIn(VIEWER, self.request.call_args_list[-1].args[0])

    def test_failure_of_one_package_does_not_stop_the_other(self):
        self.pub[f"{API}/{PLUS}/versions/1.2.3"] = 503
        self.pub[f"{API}/{VIEWER}"] = 200
        with self.assertRaises(HTTPError):
            self.main()
        self.assertEqual(self.commands()[1:], release_commands(VIEWER, "0.1.0"))

    def test_failed_validation_does_not_tag(self):
        self.run.side_effect = [None, subprocess.CalledProcessError(1, "flutter")]
        with self.assertRaises(subprocess.CalledProcessError):
            self.main()
        self.assertEqual(len(self.commands()), 2)

    def test_commit_outside_main_is_rejected(self):
        self.run.side_effect = subprocess.CalledProcessError(1, "git")
        with self.assertRaises(subprocess.CalledProcessError):
            self.main()
        self.request.assert_not_called()

    def test_existing_tag_cannot_be_moved(self):
        self.run.return_value.returncode = 0
        self.output.side_effect = ["old-commit\n", "new-commit\n"]
        with self.assertRaises(RuntimeError):
            self.main()
        self.assertEqual(len(self.commands()), 3)

    def test_retry_does_not_push_an_existing_tag(self):
        self.run.return_value.returncode = 0
        self.output.side_effect = ["same-commit\n", "same-commit\n"]
        self.main()
        self.assertEqual(len(self.commands()), 3)

    def test_invalid_version_is_rejected(self):
        self.versions[PLUS] = "not-a-version"
        with self.assertRaises(ValueError):
            self.main()
        self.assertNotIn(PLUS, str(self.request.call_args_list))


if __name__ == "__main__":
    unittest.main()
