"""Test builds from our own server (BA-24): code/scripts/store_hier.sh in a throw-away git repository.

Vault, Google Play, TestFlight, GitHub, Flutter and the app check are stand-ins; schwer.sh, scope and
watch unit are real. The vault stand-in hands out marker values, so every test can search
files, output and process list.
"""

from __future__ import annotations

import base64
import json
import os
import secrets
import shutil
import signal
import subprocess
import time
from pathlib import Path

import pytest
import yaml

WURZEL = Path(__file__).resolve().parents[3]
MARKE = f"GEHEIM-{secrets.token_hex(8)}"  # random, so that no foreign process carries it

ERSATZ = {
    "werkstatt-zugang": r"""
[ "$1" = wert ] || exit 2
case "$2" in */*) ;; *) echo "short name" >&2; exit 1 ;; esac
case "$3" in
keystore_b64) printf 'GEHEIM-MARKE-p12' | base64 ;;
*) printf 'GEHEIM-MARKE-%s' "$3" ;;
esac
""",
    "uvx": r"""
while [ "$1" != google-play ]; do shift; done; shift
[ "$GOOGLE_PLAY_SERVICE_ACCOUNT_CREDENTIALS" = GEHEIM-MARKE-json ] || exit 1
case "$1" in
get-latest-build-number) [ ! -e "$BANK/play_aus" ] || exit 1; sort -n "$BANK/play" | tail -1 ;;
tracks) [ ! -e "$BANK/play_aus" ] || exit 1
	codes=$(sed 's/.*/"&"/' "$BANK/play" | paste -sd,)
	echo "{\"track\":\"internal\",\"releases\":[{\"versionCodes\":[$codes]}]}" ;;
bundles)
	echo "$*" >>"$BANK/uploads"
	n=$(sed -E 's/.*\(([0-9]+)\).*/\1/' <<<"$*")
	case "${UPLOAD:-ok} $*" in
	ok*|entwurf*--draft) echo "$n" >>"$BANK/play" ;;
	entwurf*) echo "Only releases with status draft may be created on draft app." >&2; exit 1 ;;
	angekommen*) echo "$n" >>"$BANK/play"; echo "connection lost" >&2; exit 1 ;;
	haengt*) : >"$BANK/haengt"; exec sleep 60 ;;
	*) echo rejected >&2; exit 1 ;;
	esac ;;
esac
""",
    "flutter": r"""
[ "$1" = build ] || exit 0
[ "$(cat "$ANDROID_KEYSTORE")" = GEHEIM-MARKE-p12 ] || exit 9
[ "$ANDROID_KEYSTORE_PASSWORT" = GEHEIM-MARKE-passwort ] || exit 9
[ "$(stat -c %a "$(dirname "$ANDROID_KEYSTORE")") $(stat -c %a "$ANDROID_KEYSTORE")" = "700 600" ] || exit 8
echo "$(cat lib/a.txt) $*" >>"$BANK/gebaut"
[ "${BAU:-}" != haengt ] || { : >"$BANK/haengt"; exec sleep 60; }
[ "${BAU:-}" != rot ] || { echo "compile error" >&2; exit 1; }
mkdir -p build/app/outputs/bundle/release; echo bundle >build/app/outputs/bundle/release/app-release.aab
""",
    "keytool": 'echo "Owner: CN=${SIGNIERT:-Schnapp}, C=DE"; exit "${KEYTOOL:-0}"\n',
    # Holds back the start of the scope while $BANK/langsam exists
    "sudo": r"""
case "$*" in *" --scope "*) [ ! -e "$BANK/langsam" ] || { : >"$BANK/startet"; sleep 4; } ;; esac
exec /usr/bin/sudo "$@"
""",
    "gh": r"""
case "$1 $2" in
"run list") echo "${GH_OFFEN:-0}" ;;
"api -X") echo "$*" >>"$BANK/nachweise" ;;
"workflow run") echo "$*" >>"$BANK/aufrufe" ;;
*) exit 2 ;;
esac
""",
}


def _git(ordner: Path, *args: str) -> str:
    return subprocess.run(
        ["git", *args], cwd=ordner, check=True, capture_output=True, text=True
    ).stdout.strip()


class Bank:
    def __init__(self, tmp: Path):
        self.tmp, self.repo, self.ram = tmp, tmp / "repo", tmp / "ram"
        self.cache = tmp / "cache/schnapp-store"
        programme = tmp / "bin"
        for ordner in (self.ram, programme):
            ordner.mkdir()
        for name, text in ERSATZ.items():
            kopf = f"#!/usr/bin/env bash\nBANK='{tmp}'\n"  # the watch unit does not inherit our environment
            (programme / name).write_text(kopf + text.replace("GEHEIM-MARKE", MARKE))
            (programme / name).chmod(0o755)
        _git(tmp, "init", "-q", "--bare", "-b", "main", str(tmp / "origin.git"))
        _git(tmp, "clone", "-q", str(tmp / "origin.git"), str(self.repo))
        for k, v in (("user.name", "t"), ("user.email", "t@t"), ("commit.gpgsign", "false")):
            _git(self.repo, "config", k, v)
        skripte = self.repo / "code/scripts"
        skripte.mkdir(parents=True)
        for name in ("store_hier.sh", "schwer.sh"):
            shutil.copy(WURZEL / "code/scripts" / name, skripte / name)
        for name, text in (
            ("pruefen.sh", 'echo "$1" >>"$BANK/pruefungen"; [ "${PRUEFUNG:-}" != rot ]\n'),
            ("asc.sh", 'case "$2" in *cursor=2*) cat "$BANK/seite2" ;; *) cat "$BANK/seite1" ;; esac\n'),
        ):
            (skripte / name).write_text("#!/usr/bin/env bash\n" + text)
            (skripte / name).chmod(0o755)
        for datei, text in (
            ("pubspec.yaml", "name: x\nversion: 0.1.1+1\n"),
            ("lib/a.txt", "eins\n"),
            ("ios/b.txt", "eins\n"),
        ):
            ziel = self.repo / "code/app" / datei
            ziel.parent.mkdir(parents=True, exist_ok=True)
            ziel.write_text(text)
        self.stand = self.commit()
        (tmp / "play").write_text("4\n")
        self.testflight()
        self.akte = self.repo / ".git/store_android.jsonl"
        self.env = {
            **{k: v for k, v in os.environ.items() if not k.startswith(("SCHWER_", "STORE_"))},
            "PATH": f"{programme}:{os.environ['PATH']}",
            "BANK": str(tmp),
            "XDG_CACHE_HOME": str(tmp / "cache"),
            "STORE_RAM": str(self.ram),
            "SCHNAPP_FLUTTER": str(programme),
            "SCHWER_FREI_MB": "0",
            "SCHWER_HEISS": "0",
            "SCHWER_FREMD": str(tmp / "keine"),
        }
        self.laeufe: list[int] = []

    def commit(self, datei: str = "", text: str = "zwei\n") -> str:
        if datei:
            (self.repo / "code/app" / datei).write_text(text)
        _git(self.repo, "add", "-A")
        _git(self.repo, "commit", "-qm", "x")
        return _git(self.repo, "rev-parse", "HEAD")

    def testflight(self, *nummern: int, seite2: tuple[int, ...] = ()) -> None:
        weiter = {"next": "https://api.appstoreconnect.apple.com/v1/builds?cursor=2"} if seite2 else {}
        for datei, werte, links in (("seite1", nummern, weiter), ("seite2", seite2, {})):
            daten = [{"attributes": {"version": str(n)}} for n in werte]
            (self.tmp / datei).write_text(json.dumps({"data": daten, "links": links}))

    def zeilen(self, name: str) -> list[str]:
        datei = self.tmp / name
        return datei.read_text().splitlines() if datei.exists() else []

    def akteneintraege(self) -> list[dict]:
        return [json.loads(z) for z in self.akte.read_text().splitlines()]

    def zustaende(self) -> list[str]:
        return [e["zustand"] for e in self.akteneintraege()]

    def eintrag(self, zustand: str, nummer: str = "5") -> None:
        werte = {"id": "1", "commit": self.stand, "name": "0.1.1", "nummer": nummer}
        with self.akte.open("a") as f:
            f.write(json.dumps({**werte, "zustand": zustand}) + "\n")

    def store(self, *args: str, **env: str) -> subprocess.CompletedProcess:
        p = self.start(*args, **env)
        aus, fehler = p.communicate(timeout=60)
        assert MARKE not in aus + fehler
        return subprocess.CompletedProcess(args, p.returncode, aus, fehler)

    def start(self, *args: str, **env: str) -> subprocess.Popen:
        p = subprocess.Popen(
            [str(self.repo / "code/scripts/store_hier.sh"), *args],
            env={**self.env, **env},
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        self.laeufe.append(p.pid)
        return p

    def einheiten(self) -> list[str]:
        """Scopes, watch units and cleanup scopes that still exist (names carry the process number)."""
        aus = subprocess.run(
            ["systemctl", "list-units", "--all", "--plain", "--no-legend", "schnapp-store-*"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        namen = [z.split()[0] for z in aus.splitlines() if z.strip()]
        return [n for n in namen for p in self.laeufe if f"-wache-{p}-" in n or n.endswith(f"-{p}.scope")]

    def alles_weg(self) -> bool:
        """Without a further call: no key folder, no work folder, no scope, no watch unit."""
        return _bis(lambda: self.sauber() and not self.einheiten(), 60)

    def sauber(self) -> bool:
        """No key folder and no work folder."""
        return not list(self.ram.iterdir()) and not (self.cache / "arbeit").exists()

    def geheimnisse(self) -> list[Path]:
        suche = (MARKE.encode(), base64.b64encode(MARKE.encode())[:12])
        return [
            p
            for p in self.tmp.rglob("*")
            if p.is_file()
            and "bin" not in p.relative_to(self.tmp).parts
            and any(s in p.read_bytes() for s in suche)
        ]


@pytest.fixture(scope="session")
def echte_einheiten() -> None:
    """Only the release tests start real units; the workflow tests run everywhere."""
    probe = ["bash", "-c", "command -v systemd-run && sudo -n true"]
    if subprocess.run(probe, capture_output=True, check=False).returncode != 0:
        pytest.skip("needs systemd and sudo without a password")


@pytest.fixture
def bank(echte_einheiten, tmp_path: Path):
    b = Bank(tmp_path)
    yield b
    assert _bis(lambda: not b.einheiten(), 60)
    assert b.geheimnisse() == []


def test_android_is_checked_built_and_uploaded(bank):
    lauf = bank.store("android", bank.stand)
    assert lauf.returncode == 0, lauf.stderr
    assert bank.zeilen("pruefungen") == ["app"]
    assert "--build-name=0.1.1 --build-number=5" in bank.zeilen("gebaut")[0]
    assert "--dart-define=TESTFASSUNG=true" in bank.zeilen("gebaut")[0]
    assert "--track internal" in bank.zeilen("uploads")[0]
    assert bank.zustaende() == ["begonnen", "hochladen", "erfolg"]
    assert bank.akteneintraege()[-1]["nummer"] == "5"
    assert bank.alles_weg()


@pytest.mark.parametrize("ziel", ["android-lauf", "ios-lauf", "klaeren-lauf", "aufraeumen"])
def test_the_inner_calls_do_nothing_outside_their_scope(bank, ziel):
    bank.eintrag("hochladen")
    (bank.cache / "arbeit").mkdir(parents=True)
    (bank.cache / "arbeit/schnapp-store").touch()
    (bank.tmp / "cache/schnapp-app.lock.bereich").write_text("schnapp-store-1-1.scope\n")
    for env in ({}, {"SCHWER_INNEN": "1", "SCHWER_BEREICH": "schnapp-store-1-1.scope"}):
        assert bank.store(ziel, bank.stand, **env).returncode == 2
    assert (bank.cache / "arbeit/schnapp-store").exists() and bank.zustaende() == ["hochladen"]
    assert not bank.zeilen("pruefungen") and not bank.zeilen("nachweise")


def test_no_release_inside_another_heavy_job(bank):
    assert bank.store("android", bank.stand, SCHWER_INNEN="1").returncode == 2
    assert not bank.akte.exists() and bank.alles_weg()


def test_the_commit_is_built_not_the_working_tree(bank):
    (bank.repo / "code/app/lib/a.txt").write_text("nicht festgehalten\n")
    assert bank.store("android", bank.stand).returncode == 0
    assert bank.zeilen("gebaut")[0].startswith("eins ")


def test_the_number_is_above_both_stores(bank):
    bank.testflight(9, 11, 10)
    assert bank.store("android", bank.stand).returncode == 0
    assert bank.akteneintraege()[-1]["nummer"] == "12"


def test_the_highest_testflight_number_may_be_on_a_later_page(bank):
    bank.testflight(9, 11, seite2=(40, 3))
    assert bank.store("android", bank.stand).returncode == 0
    assert bank.akteneintraege()[-1]["nummer"] == "41"


def test_a_red_check_builds_nothing(bank):
    lauf = bank.store("android", bank.stand, PRUEFUNG="rot")
    assert lauf.returncode == 1 and "not green" in lauf.stderr
    assert not bank.zeilen("gebaut") and not bank.zeilen("uploads")
    assert bank.zustaende() == ["begonnen", "fehler"] and bank.alles_weg()


@pytest.mark.parametrize("env", [{"BAU": "rot"}, {"SIGNIERT": "Android Debug"}, {"KEYTOOL": "1"}, {}])
def test_a_failed_build_uploads_nothing(bank, env):
    if not env:
        (bank.tmp / "play_aus").touch()
    assert bank.store("android", bank.stand, **env).returncode == 1
    assert not bank.zeilen("uploads")
    assert bank.zustaende() == ["begonnen", "fehler"] and bank.alles_weg()


def test_a_draft_app_gets_a_draft_release(bank):
    lauf = bank.store("android", bank.stand, UPLOAD="entwurf")
    assert lauf.returncode == 0 and "DRAFT" in lauf.stdout
    assert [("--draft" in z) for z in bank.zeilen("uploads")] == [False, True]


@pytest.mark.parametrize(("upload", "rc", "ende"), [("angekommen", 0, "erfolg"), ("abgelehnt", 1, "fehler")])
def test_after_an_unclear_upload_play_decides(bank, upload, rc, ende):
    assert bank.store("android", bank.stand, UPLOAD=upload).returncode == rc
    assert bank.zustaende()[-1] == ende and bank.alles_weg()


def test_no_new_build_while_play_is_silent(bank):
    bank.eintrag("hochladen")
    (bank.tmp / "play_aus").touch()
    lauf = bank.store("android", bank.stand)
    assert lauf.returncode == 1 and "does not answer" in lauf.stderr
    assert not bank.zeilen("pruefungen") and not bank.zeilen("gebaut")
    assert bank.alles_weg()  # by now the watch unit has asked too
    assert bank.zustaende() == ["hochladen"]
    (bank.tmp / "play_aus").unlink()
    assert bank.store("klaeren").returncode == 0
    assert bank.zustaende() == ["hochladen", "fehler"]


@pytest.mark.parametrize(
    ("davor", "nummer", "rest", "ende"),
    [
        ("hochladen", "4", '{"zeit":"2026', "erfolg"),  # its end was cut off; Play has number 4
        ("begonnen", "", '{"zeit":"x","id":"1","name":"0.1.1","nummer":"4","zus', "erfolg"),
        ("begonnen", "", '{"zeit":"2026', "fehler"),  # number lost: never counts as built
        ("", "", "\0\0\0", "fehler"),
        ("hochladen", "4", '{"zeit":"x"}', "erfolg"),  # valid JSON, but no entry
        ("hochladen", "4", '{"id":"1","nummer":"3","zustand":"erfolg"}', "erfolg"),
        ("hochladen", "3", '{"zeit":"x"}\n{"nummer":"4"}', "fehler"),  # Play does not have number 3
        (
            "hochladen",
            "4",
            '{"id":"1","commit":"x","name":"0.1.1","nummer":"","zustand":"hochladen"}',
            "erfolg",
        ),
    ],
)
def test_a_damaged_record_blocks_until_play_has_answered(bank, davor, nummer, rest, ende):
    if davor:
        bank.eintrag(davor, nummer)
    with bank.akte.open("a") as f:
        f.write(rest)
    vorher = bank.akte.read_bytes()
    (bank.tmp / "play_aus").touch()
    assert bank.store("android", bank.stand).returncode == 1
    assert bank.alles_weg() and bank.akte.read_bytes() == vorher
    assert not bank.zeilen("pruefungen")
    (bank.tmp / "play_aus").unlink()
    assert bank.store("klaeren").returncode == 0
    letzter = json.loads(bank.akte.read_text().splitlines()[-1])
    assert letzter["zustand"] == ende
    if davor == "hochladen":
        assert (letzter["commit"], letzter["nummer"]) == (bank.stand, nummer)
    assert bank.store("android", bank.stand).returncode == 0


def test_ios_waits_for_a_damaged_record(bank):
    bank.eintrag("erfolg")
    with bank.akte.open("a") as f:
        f.write('{"zeit":"2026')
    lauf = bank.store("ios", bank.stand)
    assert lauf.returncode == 1 and "record damaged" in lauf.stderr
    assert not bank.zeilen("nachweise") and not bank.zeilen("aufrufe")


def _bis(bedingung, sekunden: float) -> bool:
    ende = time.monotonic() + sekunden
    while not bedingung():
        if time.monotonic() > ende:
            return False
        time.sleep(0.2)
    return True


def _haengt(bank: Bank, **env: str) -> subprocess.Popen:
    """Starts a release whose build or upload hangs, and looks for secrets in the process list."""
    lauf = bank.start("android", bank.stand, **env)
    assert _bis((bank.tmp / "haengt").exists, 40)
    for p in Path("/proc").glob("[0-9]*/cmdline"):
        try:
            assert MARKE.encode() not in p.read_bytes()
        except OSError:
            continue
    return lauf


@pytest.mark.parametrize("env", [{"BAU": "haengt"}, {"UPLOAD": "haengt"}])
@pytest.mark.parametrize("signal_", [signal.SIGTERM, signal.SIGKILL])
def test_an_abort_or_kill_leaves_nothing(bank, env, signal_):
    """Only the wrapper gets the signal, nobody calls anything afterwards; the watch unit also asks Play."""
    lauf = _haengt(bank, **env)
    assert len(bank.einheiten()) == 2  # scope and watch unit
    assert bool(list(bank.ram.iterdir())) == ("BAU" in env)
    lauf.send_signal(signal_)
    assert lauf.wait(timeout=40) == (143 if signal_ == signal.SIGTERM else -signal.SIGKILL)
    assert bank.alles_weg()
    assert bank.zustaende()[-1] == "fehler"
    if "UPLOAD" in env:  # Play had to be asked: the last scope was the cleanup scope of the watch unit
        letzter = (bank.tmp / "cache/schnapp-app.lock.bereich").read_text().strip()
        assert f"-wache-{lauf.pid}-" in letzter and letzter.endswith(".scope")
        zeigen = ["systemctl", "show", "-P", "ActiveState", letzter]
        assert subprocess.run(zeigen, capture_output=True, text=True).stdout.strip() == "inactive"


def test_a_kill_before_the_scope_exists_lets_nothing_start(bank):
    (bank.tmp / "langsam").touch()
    lauf = bank.start("android", bank.stand)
    assert _bis((bank.tmp / "startet").exists, 40)
    lauf.kill()
    lauf.wait(timeout=10)
    time.sleep(2)
    assert bank.einheiten()  # the watch unit stays until the launcher is gone
    assert bank.alles_weg()
    time.sleep(3)  # longer than the start was held back
    assert bank.sauber() and not bank.einheiten() and not bank.akte.exists()
    assert not (bank.tmp / "cache/schnapp-app.lock.gestartet").exists()
    assert not bank.zeilen("pruefungen") and not bank.zeilen("gebaut")


def test_ios_is_refused_without_android(bank):
    assert bank.store("ios", bank.stand).returncode == 2
    bank.eintrag("fehler")
    assert bank.store("ios", bank.stand).returncode == 2
    bank.eintrag("erfolg")
    pruefung = (bank.repo / "code/scripts/pruefen.sh").read_text()
    assert bank.store("ios", bank.commit("../scripts/pruefen.sh", pruefung + "#\n")).returncode == 2
    bank.commit("../scripts/pruefen.sh", pruefung)
    assert bank.store("ios", bank.commit("lib/a.txt")).returncode == 2
    bank.commit("lib/a.txt", "eins\n")
    for datei in ("bauabschnitte/BA-01.md", "docs/wissen.md"):  # D-47: only app/ios is an exception
        ziel = bank.repo / datei
        ziel.parent.mkdir()
        ziel.write_text("x\n")
        assert bank.store("ios", bank.commit()).returncode == 2
        ziel.unlink()
        bank.commit()
    assert not bank.zeilen("aufrufe") and not bank.zeilen("nachweise")


def test_ios_starts_with_both_proofs_and_the_same_number(bank):
    bank.eintrag("erfolg")
    lauf = bank.store("ios", bank.stand)
    assert lauf.returncode == 0, lauf.stderr
    nachweise = "\n".join(bank.zeilen("nachweise"))
    assert bank.stand in nachweise
    for nachweis in ("store/pruefung", "store/android"):
        assert f"context={nachweis} -f description=0.1.1 (5)" in nachweise
    marke = f"store-ios-5-{bank.stand[:10]}"
    assert f"--ref {marke} -f name=0.1.1 -f nummer=5" in bank.zeilen("aufrufe")[0]
    assert _git(bank.tmp / "origin.git", "rev-parse", f"{marke}^{{commit}}") == bank.stand
    assert not bank.zeilen("pruefungen")


def test_changes_only_in_ios_need_a_check_but_no_android_build(bank):
    bank.eintrag("erfolg")
    neu = bank.commit("ios/b.txt")
    assert bank.store("ios", neu, PRUEFUNG="rot").returncode == 1
    assert not bank.zeilen("aufrufe") and not bank.zeilen("nachweise")
    bank.testflight(5)
    assert bank.store("ios", neu).returncode == 0
    assert bank.zeilen("pruefungen") == ["app", "app"] and not bank.zeilen("gebaut")
    assert "nummer=6" in bank.zeilen("aufrufe")[0] and bank.sauber()


def test_no_second_ios_build_while_one_is_running(bank):
    bank.eintrag("erfolg")
    assert bank.store("ios", bank.stand, GH_OFFEN="1").returncode == 2
    assert not bank.zeilen("aufrufe")


@pytest.mark.parametrize(
    ("gruen", "nummer", "rc"),
    [
        ("store/pruefung 0.1.1 (5)\nstore/android 0.1.1 (5)", "5", 0),
        ("store/pruefung 0.1.1 (5)", "5", 1),
        ("store/android 0.1.1 (5)", "5", 1),
        ("", "5", 1),
        ("store/pruefung 0.1.1 (5)\nstore/android 0.1.1 (5)", "6", 1),
        ("store/pruefung 0.1.0 (5)\nstore/android 0.1.0 (5)", "5", 1),
        ("store/pruefung 0.1.1 (x)\nstore/android 0.1.1 (x)", "x", 1),
    ],
)
def test_the_workflow_builds_only_ios_and_only_with_proofs(tmp_path, gruen, nummer, rc):
    ablauf = yaml.safe_load((WURZEL / ".github/workflows/store.yml").read_text())
    assert list(ablauf[True]) == ["workflow_dispatch"]  # YAML reads the key `on` as true
    assert set(ablauf["jobs"]) == {"nachweise", "ios"}
    assert ablauf["jobs"]["ios"]["needs"] == "nachweise" and "if" not in ablauf["jobs"]["ios"]
    (tmp_path / "gh").write_text('#!/bin/sh\nprintf "%s\\n" "$GRUEN"\n')
    (tmp_path / "gh").chmod(0o755)
    lauf = subprocess.run(
        ["bash", "-c", ablauf["jobs"]["nachweise"]["steps"][0]["run"]],
        env={
            "PATH": f"{tmp_path}:{os.environ['PATH']}",
            "NAME": "0.1.1",
            "NUMMER": nummer,
            "GRUEN": gruen,
            "GITHUB_REPOSITORY": "x/y",
            "GITHUB_SHA": "abc",
        },
        capture_output=True,
        check=False,
    )
    assert lauf.returncode == rc
