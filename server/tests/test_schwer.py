"""One heavy job at a time (BA-24): schwer.sh with real scopes, but its own lock, sensor and app folder."""

from __future__ import annotations

import fcntl
import os
import shutil
import signal
import subprocess
import time
from pathlib import Path

import pytest

SKRIPTE = Path(__file__).resolve().parents[2] / "scripts"
pytestmark = pytest.mark.skipif(
    subprocess.run(
        ["bash", "-c", "command -v systemd-run && sudo -n true"], capture_output=True, check=False
    ).returncode
    != 0,
    reason="needs systemd and sudo without a password",
)


class Bank:
    def __init__(self, tmp: Path):
        self.tmp = tmp
        self.skripte = tmp / "code/scripts"
        self.skripte.mkdir(parents=True)
        for name in ("schwer.sh", "pruefen.sh"):
            shutil.copy(SKRIPTE / name, self.skripte / name)
        self.app = tmp / "code/app"
        (self.app / "build/test_cache").mkdir(parents=True)
        (self.app / "build/bleibt").touch()
        self.cache = tmp / "cache"
        self.cache.mkdir()
        self.sperre = self.cache / "schnapp-app.lock"
        self.fremd = tmp / "fremd.lock"
        self.fremd.touch()
        self.zone = tmp / "thermal/thermal_zone0"
        self.zone.mkdir(parents=True)
        (self.zone / "type").write_text("x86_pkg_temp\n")
        self.grad(50)
        self.env = {
            **{k: v for k, v in os.environ.items() if not k.startswith("SCHWER_")},
            "XDG_CACHE_HOME": str(self.cache),
            "SCHWER_FREMD": str(self.fremd),
            "SCHWER_THERMAL": str(self.zone.parent),
            "SCHWER_HEISS": "90",
            "SCHWER_FREI_MB": "0",
        }

    def grad(self, wert: int) -> None:
        (self.zone / "temp").write_text(f"{wert}000\n")

    def start(self, *befehl: str, **env: str) -> subprocess.Popen:
        return subprocess.Popen(
            [str(self.skripte / "schwer.sh"), "test job", *befehl],
            env={**self.env, **env},
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )

    def lauf(self, *befehl: str, **env: str) -> tuple[int, str, str]:
        p = self.start(*befehl, **env)
        aus, fehler = p.communicate(timeout=60)
        return p.returncode, aus, fehler


@pytest.fixture
def bank(tmp_path: Path) -> Bank:
    return Bank(tmp_path)


def _bis(bedingung, sekunden: float = 30) -> bool:
    ende = time.monotonic() + sekunden
    while not bedingung():
        if time.monotonic() > ende:
            return False
        time.sleep(0.1)
    return True


def _lebt(bereich: str) -> bool:
    aus = subprocess.run(
        ["systemctl", "show", "-P", "ActiveState", bereich],
        capture_output=True,
        text=True,
        check=False,
    )
    return aus.stdout.strip() not in ("inactive", "failed")


def test_limits_hold_and_the_return_code_is_passed_on(bank):
    rc, aus, _ = bank.lauf(
        "bash",
        "-c",
        'cd "/sys/fs/cgroup$(sed -n s/^0:://p /proc/self/cgroup)" && '
        "cat memory.max memory.swap.max cpu.max; exit 5",
    )
    assert rc == 5
    assert aus.split() == [str(4 * 2**30), str(2**30), "300000", "100000"]


def test_a_taken_lock_is_busy_and_never_green(bank):
    with bank.sperre.open("w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        rc, _, fehler = bank.lauf("touch", str(bank.tmp / "lief"), SCHWER_WARTEN="1")
        assert rc == 75 and "BUSY" in fehler
        (bank.app / "pubspec.yaml").touch()
        pruefung = subprocess.run(
            [str(bank.skripte / "pruefen.sh"), "app"],
            env={**bank.env, "SCHWER_WARTEN": "1"},
            capture_output=True,
            check=False,
        )
        assert pruefung.returncode == 75
    assert not (bank.tmp / "lief").exists()


def test_it_waits_for_trubbel_and_never_holds_that_lock(bank):
    with bank.fremd.open("w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        rc, _, fehler = bank.lauf("true", SCHWER_WARTEN="1")
        assert rc == 75 and "trubbel-app" in fehler
        p = bank.start("sleep", "1")
        time.sleep(1)
        assert p.poll() is None and not (bank.cache / "schnapp-app.lock.gestartet").exists()
        fcntl.flock(f, fcntl.LOCK_UN)
        while p.poll() is None:  # free for others the whole time
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.flock(f, fcntl.LOCK_UN)
            time.sleep(0.02)
        assert p.returncode == 0


def test_low_disk_clears_only_our_test_cache_and_then_stops(bank):
    rc, _, fehler = bank.lauf("touch", str(bank.tmp / "lief"), SCHWER_FREI_MB="999999999")
    assert rc == 73 and "NO SPACE" in fehler
    assert not (bank.app / "build/test_cache").exists()
    assert (bank.app / "build/bleibt").exists() and not (bank.tmp / "lief").exists()


def test_enough_disk_leaves_the_test_cache(bank):
    assert bank.lauf("true")[0] == 0
    assert (bank.app / "build/test_cache").exists()


def test_a_hot_cpu_is_waited_for_and_stops_at_the_limit(bank):
    bank.grad(96)
    rc, _, fehler = bank.lauf("touch", str(bank.tmp / "lief"), SCHWER_WARTEN="1")
    assert rc == 72 and "TOO HOT" in fehler and not (bank.tmp / "lief").exists()
    p = bank.start("true")
    time.sleep(1)
    assert p.poll() is None
    bank.grad(60)
    assert p.wait(timeout=30) == 0


def test_the_time_limit_has_its_own_code(bank):
    rc, _, fehler = bank.lauf("sleep", "60", SCHWER_GESAMT="6", SCHWER_WARTEN="1")
    assert rc == 124 and "TIME LIMIT" in fehler


def _bereich(bank: Bank) -> str:
    return (bank.cache / "schnapp-app.lock.bereich").read_text().strip()


def test_an_abort_ends_the_scope_and_cleans_up(bank):
    marke = bank.tmp / "geraeumt"
    p = subprocess.Popen(
        [bank.skripte / "schwer.sh", "--aufraeumen", f"touch '{marke}'", "test job", "sleep", "60"],
        env=bank.env,
    )
    assert _bis((bank.cache / "schnapp-app.lock.gestartet").exists)
    marke.unlink()
    p.terminate()
    assert p.wait(timeout=40) == 143
    assert marke.exists() and not _lebt(_bereich(bank))


def test_an_abort_before_the_start_kills_no_process_group(bank):
    """The scope cannot be ended and no launcher exists yet: `kill 0` would hit the caller's group."""
    programme = bank.tmp / "bin"
    programme.mkdir()
    for name, text in (
        ("systemctl", "echo active"),  # „still running“, whatever is asked
        ("sudo", f'echo "$*" >>"{bank.tmp}/sudo"'),
    ):
        (programme / name).write_text(f"#!/bin/sh\n{text}\n")
        (programme / name).chmod(0o755)
    with bank.fremd.open("w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        p = bank.start("true", PATH=f"{programme}:{os.environ['PATH']}", SCHWER_ENDE="1")
        assert "waits for the heavy job of trubbel-app" in p.stderr.readline()
        p.terminate()
        _, fehler = p.communicate(timeout=40)
    assert p.returncode == 143 and "NOT ENDED" in fehler
    befehle = (bank.tmp / "sudo").read_text()
    assert "systemctl stop" in befehle and "kill" not in befehle


def test_the_next_job_ends_what_a_killed_wrapper_left(bank):
    p = bank.start("sleep", "60")
    assert _bis((bank.cache / "schnapp-app.lock.gestartet").exists)
    alt = _bereich(bank)
    p.send_signal(signal.SIGKILL)
    p.wait(timeout=10)
    assert _lebt(alt)
    assert bank.lauf("true")[0] == 0
    assert not _lebt(alt)
