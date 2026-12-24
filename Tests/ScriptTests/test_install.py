import os
from pathlib import Path
import pty
import select
import shutil
import subprocess
import tempfile
import time
import unittest


class InstallTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        scripts = self.root / "Scripts"
        scripts.mkdir()
        repository = Path(__file__).resolve().parents[2]
        shutil.copy2(repository / "Scripts/install.sh", scripts / "install.sh")
        self.script = scripts / "install.sh"
        self.write_executable(scripts / "verify-bundle.sh", "exit 0\n")
        self.fake_bin = self.root / "fake-bin"
        self.fake_bin.mkdir()
        self.write_executable(self.fake_bin / "pgrep", "exit 1\n")
        self.write_executable(self.fake_bin / "codesign", 'exit "${FAKE_CODESIGN_STATUS:-0}"\n')
        for command in ["qlmanage", "pluginkit"]:
            self.write_executable(self.fake_bin / command, "exit 0\n")
        self.source = self.root / "candidate.app"
        (self.source / "Contents/MacOS").mkdir(parents=True)
        self.write_executable(self.source / "Contents/MacOS/Downright", "exit 0\n")
        self.write_executable(self.source / "Contents/MacOS/down", "exit 0\n")
        (self.source / "generation").write_text("new")
        applications = self.root / "Applications"
        applications.mkdir()
        self.destination = applications / "Downright.app"
        self.destination.mkdir()
        (self.destination / "generation").write_text("old")
        self.bin_destination = self.root / "bin"

    @staticmethod
    def write_executable(path, body):
        path.write_text("#!/bin/bash\n" + body)
        path.chmod(0o755)

    def environment(self, **overrides):
        environment = dict(os.environ)
        environment.pop("STAGED_APP", None)
        # A user's non-interactive bash startup file would prepend the host's
        # ~/.local/bin and hide the controlled PATH/fake commands below.
        environment.pop("BASH_ENV", None)
        for key in ("BIN_DEST", "CLI_SCOPE", "GLOBAL_BIN_DEST"):
            environment.pop(key, None)
        environment.update(
            APP_SOURCE=str(self.source),
            APP_DEST=str(self.destination),
            PATH=f"{self.fake_bin}:/usr/bin:/bin:/usr/sbin:/sbin",
        )
        for key, value in overrides.items():
            if value is None:
                environment.pop(key, None)
            else:
                environment[key] = str(value)
        return environment

    def install(self, **overrides):
        overrides.setdefault("BIN_DEST", str(self.bin_destination))
        return subprocess.run(
            ["/bin/bash", str(self.script)], env=self.environment(**overrides),
            capture_output=True, text=True, timeout=10, stdin=subprocess.DEVNULL,
        )

    def assert_no_staging_directories(self):
        self.assertEqual(list(self.destination.parent.glob(".downright-*")), [])

    def test_environment_drops_a_host_bash_startup_file(self):
        previous = os.environ.get("BASH_ENV")
        os.environ["BASH_ENV"] = str(self.root / "bash-env")
        try:
            self.assertNotIn("BASH_ENV", self.environment())
        finally:
            if previous is None:
                os.environ.pop("BASH_ENV", None)
            else:
                os.environ["BASH_ENV"] = previous

    def test_installs_the_verified_candidate_and_links_its_cli(self):
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.destination / "generation").read_text(), "new")
        self.assertEqual(
            os.readlink(self.bin_destination / "down"),
            str(self.destination / "Contents/MacOS/down"),
        )
        self.assertEqual(os.readlink(self.bin_destination / "md"), str(self.destination / "Contents/MacOS/down"))
        self.assert_no_staging_directories()

    def test_defaults_to_the_current_user_cli_when_not_interactive(self):
        home = self.root / "home"
        home.mkdir()
        result = self.install(BIN_DEST=None, HOME=home)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("No terminal: linking the CLI for the current user only", result.stdout)
        user_bin = home / ".local" / "bin"
        self.assertEqual(
            os.readlink(user_bin / "down"),
            str(self.destination / "Contents/MacOS/down"),
        )
        self.assertEqual(
            os.readlink(user_bin / "md"),
            str(self.destination / "Contents/MacOS/down"),
        )

    def test_explicit_scopes_select_user_or_global_destination(self):
        home = self.root / "home"
        home.mkdir()
        global_bin = self.root / "global-bin"
        user_result = self.install(BIN_DEST=None, CLI_SCOPE="user", HOME=home)
        self.assertEqual(user_result.returncode, 0, user_result.stdout + user_result.stderr)
        self.assertEqual(
            os.readlink(home / ".local" / "bin" / "down"),
            str(self.destination / "Contents/MacOS/down"),
        )
        global_result = self.install(
            BIN_DEST=None, CLI_SCOPE="global",
            GLOBAL_BIN_DEST=str(global_bin), HOME=home,
        )
        self.assertEqual(global_result.returncode, 0, global_result.stdout + global_result.stderr)
        self.assertIn("for everyone on this host", global_result.stdout)
        self.assertEqual(
            os.readlink(global_bin / "down"),
            str(self.destination / "Contents/MacOS/down"),
        )
        self.assertEqual(
            os.readlink(global_bin / "md"),
            str(self.destination / "Contents/MacOS/down"),
        )

    def test_interactive_prompt_preselects_current_user(self):
        home = self.root / "home"
        home.mkdir()
        master, slave = pty.openpty()
        process = subprocess.Popen(
            ["/bin/bash", str(self.script)],
            env=self.environment(BIN_DEST=None, HOME=home),
            stdin=slave, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        os.close(slave)
        output = b""
        try:
            deadline = time.time() + 10
            while b"Choose [1]: " not in output and time.time() < deadline:
                ready, _, _ = select.select([process.stdout], [], [], 0.1)
                if ready:
                    chunk = os.read(process.stdout.fileno(), 4096)
                    if not chunk:
                        break
                    output += chunk
            self.assertIn(b"Choose [1]: ", output, output.decode(errors="replace"))
            os.write(master, b"\n")
            rest, _ = process.communicate(timeout=10)
            output += rest
        finally:
            os.close(master)
            if process.poll() is None:
                process.kill()
                process.communicate()
        self.assertEqual(process.returncode, 0, output.decode(errors="replace"))
        self.assertIn(b"Only for the current user", output)
        self.assertEqual(
            os.readlink(home / ".local" / "bin" / "down"),
            str(self.destination / "Contents/MacOS/down"),
        )

    def test_preserves_an_existing_md_command(self):
        self.write_executable(self.fake_bin / "md", "exit 0\n")
        result = self.install()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((self.bin_destination / "md").exists())
        self.assertTrue((self.fake_bin / "md").exists())

    def test_missing_explicit_candidate_never_builds_a_substitute(self):
        marker = self.root / "unexpected-build"
        self.write_executable(self.script.parent / "bundle-app.sh", f'touch "{marker}"\nexit 1\n')
        environment = dict(os.environ, APP_SOURCE=str(self.root / "missing.app"), APP_DEST=str(self.destination))
        result = subprocess.run(["/bin/bash", str(self.script)], env=environment, capture_output=True, text=True, timeout=10)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(marker.exists())
        self.assertEqual((self.destination / "generation").read_text(), "old")

    def test_failed_staged_signature_keeps_the_installed_app(self):
        result = self.install(FAKE_CODESIGN_STATUS="1")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.destination / "generation").read_text(), "old")
        self.assert_no_staging_directories()

    def test_failed_swap_restores_the_installed_app(self):
        self.write_executable(
            self.fake_bin / "mv",
            'case "$1" in */.downright-install.*/Downright.app) exit 1;; esac\n'
            'exec /bin/mv "$@"\n',
        )
        result = self.install()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.destination / "generation").read_text(), "old")
        self.assert_no_staging_directories()


if __name__ == "__main__":
    unittest.main()
