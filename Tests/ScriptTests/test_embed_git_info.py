"""The build scripts embed the commit, branch, date and dirty state."""
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


REPOSITORY = Path(__file__).resolve().parents[2]


class EmbedGitInfoTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        scripts = self.root / "Scripts"
        scripts.mkdir()
        self.script = scripts / "embed-git-info.sh"
        shutil.copy2(REPOSITORY / "Scripts/embed-git-info.sh", self.script)
        (self.root / ".build").mkdir()
        self.plist = self.root / ".build/Info.plist"
        self.plist.write_bytes(plistlib.dumps({"CFBundleVersion": "1"}))
        self.git("init", "-b", "main")
        self.git("config", "user.email", "test@example.com")
        self.git("config", "user.name", "Test")
        (self.root / ".gitignore").write_text(".build/\n")
        (self.root / "file.txt").write_text("one\n")
        self.git("add", ".gitignore", "file.txt", "Scripts/embed-git-info.sh")
        self.git("commit", "-m", "initial")
        self.commit = self.output("rev-parse", "HEAD")

    def git(self, *arguments):
        subprocess.run(["git", "-C", str(self.root), *arguments], check=True,
                       capture_output=True, text=True)

    def output(self, *arguments):
        return subprocess.check_output(["git", "-C", str(self.root), *arguments],
                                       text=True).strip()

    def run_script(self):
        result = subprocess.run(["/bin/bash", str(self.script), str(self.plist)],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        return plistlib.loads(self.plist.read_bytes())

    def test_clean_checkout_embeds_commit_branch_date_and_clean_state(self):
        values = self.run_script()
        self.assertEqual(values["DownrightGitCommit"], self.commit)
        self.assertEqual(values["DownrightGitBranch"], "main")
        self.assertTrue(values["DownrightGitDate"].startswith(
            self.output("log", "-1", "--format=%cs")))
        self.assertIs(values["DownrightGitDirty"], False)

    def test_dirty_tree_is_marked(self):
        (self.root / "file.txt").write_text("changed\n")
        self.assertIs(self.run_script()["DownrightGitDirty"], True)
        (self.root / "untracked.txt").write_text("new\n")
        self.git("checkout", "--", "file.txt")
        self.assertIs(self.run_script()["DownrightGitDirty"], True)

    def test_detached_head_is_named_detached(self):
        self.git("checkout", "--detach")
        self.assertEqual(self.run_script()["DownrightGitBranch"], "detached")

    def test_non_git_tree_leaves_the_plist_unchanged(self):
        shutil.rmtree(self.root / ".git")
        before = self.plist.read_bytes()
        result = subprocess.run(["/bin/bash", str(self.script), str(self.plist)],
                                capture_output=True, text=True, timeout=5)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.plist.read_bytes(), before)


if __name__ == "__main__":
    unittest.main()
