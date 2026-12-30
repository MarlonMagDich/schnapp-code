"""The operating scripts in a sandbox: absolute paths point below tmp_path, system commands are stand-ins."""

from __future__ import annotations

import grp
import os
import pwd
import re
import subprocess
import time
from pathlib import Path

import pytest

BETRIEB = Path(__file__).resolve().parents[2] / "betrieb"
OLD, NEW = "a" * 40, "b" * 40


def _script(path: Path, body: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"#!/bin/bash\n{body}\n")
    path.chmod(0o755)


class Server:
    def __init__(self, root: Path) -> None:
        self.root = root
        self.releases = root / "opt/schnapp-releases"
        self.code = root / "opt/schnapp"
        for folder in ("run/lock", "etc/schnapp", "var/lib", "opt/schnapp-releases"):
            (root / folder).mkdir(parents=True)
        (root / "etc/schnapp/schnapp.env").write_text("X=1\n")
        (self.code / "server").mkdir(parents=True)
        _script(self.code / "betrieb/einrichten.sh", "exit 0")
        text = (BETRIEB / "deploy.sh").read_text()
        text = re.sub(r"(?<![\w.}])/(opt|etc|run|var)/", rf"{root}/\1/", text)
        (self.code / "betrieb/deploy.sh").write_text(text.replace("FRIST=60", "FRIST=2"))
        _script(root / "opt/uv/bin/uv", "exit 0")
        for name in ("journalctl", "runuser", "systemd-run"):
            _script(root / f"bin/{name}", "exit 0")
        _script(root / "bin/df", "echo Avail; echo 5000M")
        # The service runs the version that was linked at its last successful restart
        _script(
            root / "bin/systemctl",
            f"""echo "$*" >>{root}/systemctl.log
[[ $1 == restart ]] || exit 0
v=$(readlink {self.releases}/current)
[[ $v != "$(cat {root}/kaputt 2>/dev/null)" ]] || exit 1
echo "$v" >{root}/laeuft""",
        )
        _script(root / "bin/curl", f'echo "{{\\"version\\":\\"$(cat {root}/laeuft)\\"}}"')

    def deploy(self, version: str) -> subprocess.CompletedProcess[str]:
        (self.code / "RELEASE").write_text(version + "\n")
        env = {**os.environ, "PATH": f"{self.root}/bin:{os.environ['PATH']}"}
        command = ["bash", str(self.code / "betrieb/deploy.sh")]
        return subprocess.run(command, env=env, capture_output=True, text=True, timeout=60)

    @property
    def current(self) -> str:
        return os.readlink(self.releases / "current")

    @property
    def running(self) -> str:
        return (self.root / "laeuft").read_text().strip()


@pytest.fixture
def server(tmp_path: Path) -> Server:
    return Server(tmp_path)


def test_deploy_succeeds_without_releases_to_prune(server: Server) -> None:
    for version in (OLD, OLD, NEW):  # first deployment, redeployment, next version
        result = server.deploy(version)
        assert result.returncode == 0, result.stderr
        assert (server.current, server.running) == (version, version)


def test_deploy_prunes_to_three_releases(server: Server) -> None:
    for digit in "12345":
        assert server.deploy(digit * 40).returncode == 0
    left = {p.name for p in server.releases.iterdir() if p.is_dir() and not p.is_symlink()}
    assert len(left) == 3
    assert {"4" * 40, "5" * 40} <= left


def test_deploy_removes_recorded_timetables(server: Server) -> None:
    assert server.deploy(OLD).returncode == 0
    ordner = [server.code / "server/tests/daten", server.releases / OLD / "server/tests/daten"]
    for o in ordner:
        o.mkdir(parents=True)
        (o / "fahrplan_stadt.json").write_text("{}")
    assert server.deploy(NEW).returncode == 0
    assert not list(server.root.rglob("fahrplan_*")) and (server.releases / NEW / "server").is_dir()


def test_deploy_reports_a_grep_error_while_pruning(server: Server) -> None:
    _script(server.root / "bin/grep", '[[ $1 != -vx ]] || exit 2\nexec /usr/bin/grep "$@"')
    result = server.deploy(NEW)
    assert result.returncode != 0
    assert "running and healthy" not in result.stdout
    assert (server.current, server.running) == (NEW, NEW)


def test_failed_restart_returns_to_previous_release(server: Server) -> None:
    assert server.deploy(OLD).returncode == 0
    (server.root / "kaputt").write_text(NEW)
    result = server.deploy(NEW)
    assert result.returncode == 1
    assert "returned to previous version" in result.stderr
    assert (server.current, server.running) == (OLD, OLD)
    restarts = (server.root / "systemctl.log").read_text().splitlines()
    assert restarts == ["restart schnapp"] * 3
    assert not (server.releases / NEW).exists()


def _datei(source: Path, target: Path) -> subprocess.CompletedProcess[str]:
    function = re.search(r"^datei\(\) \{\n.*?^\}", (BETRIEB / "einrichten.sh").read_text(), re.M | re.S)
    assert function
    user = pwd.getpwuid(os.getuid()).pw_name
    script = f'set -euo pipefail\n{function[0]}\ndatei "$1" "$2" 0640 {user}\necho "geaendert=$geaendert"'
    command = ["bash", "-c", script, "bash", str(source), str(target)]
    return subprocess.run(command, capture_output=True, text=True, timeout=10)


def test_datei_repairs_mode_and_stops_on_failure(tmp_path: Path) -> None:
    if grp.getgrgid(os.getgid()).gr_name != pwd.getpwuid(os.getuid()).pw_name:
        pytest.skip("needs a user with a group of the same name")
    source, target = tmp_path / "quelle", tmp_path / "ziel"
    source.write_text("x\n")
    assert "geaendert=1" in _datei(source, target).stdout
    assert "geaendert=0" in _datei(source, target).stdout
    target.chmod(0o666)
    assert "geaendert=1" in _datei(source, target).stdout
    assert target.stat().st_mode & 0o777 == 0o640
    failed = _datei(source, source / "unmoeglich")
    assert failed.returncode != 0
    assert "changed" not in failed.stdout


def test_database_password_is_no_process_argument() -> None:
    text = (BETRIEB / "geheimnisse.sh").read_text()
    assert "--arg" not in text
    line = next(line for line in text.splitlines() if line.startswith("passwort_url="))
    command = ["bash", "-c", f'passwort="a b/%\'ü"\n{line}\necho "$passwort_url"']
    result = subprocess.run(command, capture_output=True, text=True, timeout=10)
    assert result.stdout == "a%20b%2F%25%27%C3%BC\n"


def test_dump_before_a_deployment_expires_without_a_job_of_ours(tmp_path: Path) -> None:
    """The real rule on a stand-in folder: 6 days, and the daily run of systemd makes at most 7."""
    ordner = tmp_path / "vor-deploy"
    ordner.mkdir()
    user, group = pwd.getpwuid(os.getuid()).pw_name, grp.getgrgid(os.getgid()).gr_name
    text = (BETRIEB / "dateien/tmpfiles.conf").read_text()
    text = text.replace("/var/lib/schnapp-sicherung/vor-deploy", str(ordner))
    regel = tmp_path / "regel.conf"
    regel.write_text(text.replace("root root", f"{user} {group}"))
    now = time.time()
    for name, tage in (("alt.dump", 6.1), ("jung.dump", 5.9)):
        (ordner / name).touch()
        os.utime(ordner / name, (now, now - tage * 86400))  # read just now: must not count
    command = ["systemd-tmpfiles", "--clean", str(regel)]
    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
    assert result.returncode == 0, result.stderr
    assert [d.name for d in ordner.iterdir()] == ["jung.dump"]
    # The timer of our own retired nightly backup is absent
    assert not (BETRIEB / "dateien/schnapp-sicherung.timer").exists()
