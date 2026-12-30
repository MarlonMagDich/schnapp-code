"""Photo answers and the other requests about questions, over the real server."""

import asyncio
import io
import os
import time
import uuid
from datetime import timedelta

import pytest
from livehilfe import bild, konto_anlegen
from PIL import Image
from test_api import bearer, firebase, settings  # noqa: F401  (fixtures)
from test_konto import HIER, leute, partie, zeile  # noqa: F401  (fixture)

from schnapp import foto
from schnapp.errors import ApiError
from schnapp.karte import flaeche
from schnapp.karte.gebiet import Spielgebiet
from schnapp.spiel.kern import Aktion


def geoeffnet(roh):
    return Image.open(io.BytesIO(roh))


def test_small_and_without_metadata():
    roh = bild((3000, 2000), comment=b"Geheimnis")
    assert geoeffnet(roh).getexif().get_ifd(0x8825)[1] == "N"  # the place really was in it
    neu = foto.verkleinern(roh)
    b = geoeffnet(neu)
    assert (b.format, b.size, dict(b.getexif())) == ("JPEG", (1600, 1067), {})
    assert set(b.info) <= {"jfif", "jfif_version", "jfif_unit", "jfif_density", "progressive", "progression"}
    assert b"Geheim" not in neu and b"Exif" not in neu
    assert foto.verkleinern(bild((40, 30))) and geoeffnet(foto.verkleinern(bild((40, 30)))).size == (40, 30)


def test_direction_is_kept():
    b = geoeffnet(foto.verkleinern(bild((400, 300), drehung=6)))  # held upright: turn right by 90°
    assert b.size == (300, 400)
    rot, _, blau = b.getpixel((150, 20))
    assert rot > 200 > 60 > blau  # the left half is at the top now


@pytest.mark.parametrize("art", ["PNG", "WEBP"])
def test_other_formats(art):
    assert geoeffnet(foto.verkleinern(bild(art=art))).format == "JPEG"


def test_transparent_picture():
    aus = io.BytesIO()
    Image.new("RGBA", (20, 20), (0, 0, 0, 0)).save(aus, "PNG")
    assert geoeffnet(foto.verkleinern(aus.getvalue())).getpixel((5, 5)) == (255, 255, 255)


def test_what_is_no_photo(monkeypatch):
    gif = io.BytesIO()
    Image.new("RGB", (5, 5)).save(gif, "GIF")
    for roh in (b"", b"<svg/>", gif.getvalue(), bild()[:300]):
        with pytest.raises(ApiError, match="foto_ungueltig"):
            foto.verkleinern(roh)
    monkeypatch.setattr(foto, "HOECHSTENS_PIXEL", 1000)
    with pytest.raises(ApiError, match="zu_gross"):
        foto.verkleinern(bild())


def fremd(p):
    """u3 has an account but is not in the game."""
    konto_anlegen(p.database, "u3")
    p.firebase.users["u3"] = {"localId": "u3", "validSince": "0"}


async def ablegen(p):
    kennung = uuid.uuid4()
    async with p.app.state.ablage.pool.connection() as conn, conn.transaction():
        await p.app.state.fotos.ablegen(conn, kennung, p.spiel, p.konto["u1"], b"x")
    return kennung


def dateien(p):
    return sorted(d.name for d in p.app.state.settings.photo_dir.iterdir())


async def test_photo_answer(partie):  # noqa: F811
    p = partie
    await p.suchen()
    kennung = str(uuid.uuid4())
    antwort = await p.foto(bild((2000, 1000)), id=kennung)
    assert (antwort.status_code, antwort.content) == (204, b"")
    await p.b.bis(lambda: "antwort_gesendet" in p.b.arten())
    [gesendet] = [e["daten"] for e in p.b.liste if e["art"] == "antwort_gesendet"]
    name = gesendet["antwort"]["foto"]
    assert dateien(p) == [f"{name}.jpg"]
    assert zeile(p.database, "SELECT account_id FROM photos") == (p.konto["u1"],)
    pfad = f"/v1/spiele/{p.spiel}/fotos/"
    for uid in ("u1", "u2"):
        antwort = await p.frage("GET", pfad + name, uid)
        assert antwort.headers["content-type"] == "image/jpeg"
        assert "no-store" in antwort.headers["cache-control"]
        assert geoeffnet(antwort.content).size == (1600, 800)
    # Nobody else, and no hint that it exists
    fremd(p)
    assert (await p.frage("GET", pfad + name, "u3")).status_code == 404
    assert (await p.frage("GET", pfad + str(uuid.uuid4()))).status_code == 404
    # Sent again after a lost answer: done already, nothing is stored twice
    fuer = gesendet["fuer"]
    params = {"fuer": fuer, "runde": 1, "nr": 1, "id": kennung}
    antwort = await p.frage("POST", pfad[:-1], params=params, content=bild())
    assert antwort.status_code == 204 and len(dateien(p)) == 1
    # Nobody waits for this one
    antwort = await p.frage("POST", pfad[:-1], params=params | {"id": str(uuid.uuid4())}, content=bild())
    assert (antwort.status_code, antwort.json()["fehler"]) == (409, "keine_frage")
    # The file is gone, the row in the history stays
    await p.app.state.fotos.loeschen(p.konto["u1"])
    assert (await p.frage("GET", pfad + name)).status_code == 404 and dateien(p) == []


async def test_refused_photos_leave_nothing(partie, monkeypatch):  # noqa: F811
    p = partie
    await p.suchen()
    for roh, uid, status, code in (
        (bild(), "u2", 409, "nur_verstecker"),
        (b"kein Bild", "u1", 422, "foto_ungueltig"),
        (b"x" * (foto.HOECHSTENS_BYTES + 1), "u1", 413, "zu_gross"),
    ):
        antwort = await p.foto(roh, uid=uid)
        assert (antwort.status_code, antwort.json()["fehler"]) == (status, code)

    async def stueckweise():
        for _ in range(13):
            yield b"x" * 1024 * 1024

    antwort = await p.foto(stueckweise())  # without a length
    assert (antwort.status_code, antwort.json()["fehler"]) == (413, "zu_gross")
    # The question ends while the picture is made smaller
    ablage, echt = p.app.state.ablage, foto.verkleinern
    schleife = asyncio.get_running_loop()

    def langsam(roh):
        z = ablage._spiele[p.spiel].z
        fuer = next(iter(z.runde.fragen))
        uhr = ablage.uhr
        ablage.uhr = lambda: uhr() + foto_zeit
        asyncio.run_coroutine_threadsafe(ablage.fortschreiben(p.spiel), schleife).result(5)
        assert fuer not in ablage._spiele[p.spiel].z.runde.fragen
        return echt(roh)

    foto_zeit = timedelta(minutes=11)
    monkeypatch.setattr(foto, "verkleinern", langsam)
    antwort = await p.foto(bild())
    assert (antwort.status_code, antwort.json()["fehler"]) == (409, "keine_frage")
    assert dateien(p) == [] and zeile(p.database, "SELECT count(*) FROM photos") == (0,)


async def test_photo_answers_only_its_own_question(partie, monkeypatch):  # noqa: F811
    p = partie
    await p.suchen()
    ablage, echt = p.app.state.ablage, foto.verkleinern
    schleife = asyncio.get_running_loop()

    async def neue_frage():
        """The first question runs out while its photo is on the way, and the next one is asked."""
        uhr = ablage.uhr
        ablage.uhr = lambda: uhr() + timedelta(minutes=11)
        await ablage.fortschreiben(p.spiel)
        jetzt = ablage.uhr()
        daten = {"art": "foto", "parameter": {"motiv": "weg"}}
        await ablage.ausfuehren(
            p.spiel, Aktion("frage_stellen", jetzt, jetzt, str(p.konto["u2"]), daten=daten)
        )

    def langsam(roh):
        asyncio.run_coroutine_threadsafe(neue_frage(), schleife).result(5)
        return echt(roh)

    monkeypatch.setattr(foto, "verkleinern", langsam)
    antwort = await p.foto(bild())
    assert (antwort.status_code, antwort.json()["fehler"]) == (409, "keine_frage")
    [offen] = ablage._spiele[p.spiel].z.runde.fragen.values()
    assert offen.nr == 2 and dateien(p) == []
    monkeypatch.undo()
    for falsch in ({"nr": 1}, {"runde": 2}):
        assert (await p.foto(bild(), **falsch)).json()["fehler"] == "keine_frage"
    assert (await p.foto(bild())).status_code == 204


async def test_photo_and_answer_are_stored_together(partie, monkeypatch):  # noqa: F811
    p = partie
    await p.suchen()
    echt = p.app.state.fotos.ablegen

    async def abbruch(*alles):
        await echt(*alles)
        raise ApiError("nicht_gefunden")

    monkeypatch.setattr(p.app.state.fotos, "ablegen", abbruch)
    assert (await p.foto(bild())).status_code == 404
    assert zeile(p.database, "SELECT count(*) FROM photos") == (0,)
    assert zeile(p.database, "SELECT count(*) FROM events WHERE kind = 'antwort_gesendet'") == (0,)
    [rest] = p.app.state.settings.photo_dir.iterdir()
    os.utime(rest, (time.time() - 9999,) * 2)
    assert await p.app.state.fotos.aufraeumen() == 1  # nothing refers to it
    monkeypatch.undo()
    await p.app.state.ablage.fortschreiben(p.spiel)  # reads the game from the database again
    assert (await p.foto(bild())).status_code == 204
    assert zeile(p.database, "SELECT count(*) FROM photos") == (1,) and len(dateien(p)) == 1


async def test_no_photo_of_a_deleted_account(partie):  # noqa: F811
    p = partie
    zeile(
        p.database,
        "UPDATE accounts SET firebase_uid = NULL, display_name = NULL, symbol = NULL,"
        " age_confirmed_on = NULL, notice_version = NULL, notice_confirmed_at = NULL, deleted_at = now()"
        " WHERE id = %s",
        p.konto["u1"],
    )
    with pytest.raises(ApiError, match="konto_fehlt"):
        await ablegen(p)
    assert dateien(p) == []


async def test_files_without_a_row_are_cleared(partie):  # noqa: F811
    p, fotos = partie, partie.app.state.fotos
    bleibt = await ablegen(p)
    for name, alter in ((str(bleibt), 9999), (str(uuid.uuid4()), 9999), (neu := str(uuid.uuid4()), 10)):
        datei = p.app.state.settings.photo_dir / f"{name}.jpg"
        datei.write_bytes(b"x")
        os.utime(datei, (time.time() - alter,) * 2)
    assert await fotos.aufraeumen() == 1
    assert dateien(p) == sorted([f"{bleibt}.jpg", f"{neu}.jpg"])


async def test_catalogue_and_areas(partie):  # noqa: F811
    p = partie
    await p.suchen()
    pfad = f"/v1/spiele/{p.spiel}/"
    katalog = (await p.frage("GET", pfad + "fragen", "u2")).json()
    arten = {k["art"]: k for k in katalog["fragen"]}
    assert arten["radar"]["varianten"][0]["grund"] is None
    assert arten["vergleich"]["varianten"][0]["grund"] == "orte_fehlen"  # this game has no map data
    assert katalog["ortsarten"]["museum"] == "Museum" and katalog["motive"]["baum"]
    frage = {"art": "radar", "parameter": {"radius_m": 1000}}
    assert (await p.b.tue("frage_stellen", ort=HIER, art="radar", parameter={"radius_m": 7}))["fehler"] == (
        "frage_unbekannt"
    )
    assert (await p.b.tue("frage_stellen", ort=HIER, **frage))["ok"]
    await p.a.bis(lambda: p.a.sicht["runde"]["fragen"])
    [offen] = p.a.sicht["runde"]["fragen"].values()
    assert (offen["antwort"], offen["parameter"]) == ("ja", {"radius_m": 1000})
    [offen] = p.b.sicht["runde"]["fragen"].values()
    assert "antwort" not in offen
    form = flaeche.aus_umkreis(9.17, 47.66, 5000)
    area = {"form": flaeche.als_geojson(form), "flaeche_m2": flaeche.groesse_m2(form)}
    await p.app.state.ablage.ansehen(p.spiel, lambda s: setattr(s, "gebiet", Spielgebiet(area)))
    leer = (await p.frage("GET", pfad + "ausgeschlossen", "u2")).json()
    # Nothing ruled out yet: the edge lies one zone radius around the whole game area
    rand, teile = leer.pop("rand"), leer.pop("teile")
    assert leer == {"runde": 1, "gesamt": None, "anteil": 0, "antworten": []}
    assert len(teile) == 1 and flaeche.aus_eigenem(rand).contains(form)
    fremd(p)
    for ziel in ("fragen", "ausgeschlossen"):
        for spiel in (p.spiel, uuid.uuid4()):
            antwort = await p.frage("GET", f"/v1/spiele/{spiel}/{ziel}", "u3")
            assert (antwort.status_code, antwort.json()["fehler"]) == (403, "nicht_dabei")


async def test_photo_against_a_curse(partie):  # noqa: F811
    p = partie
    await p.suchen()
    ablage = p.app.state.ablage
    spiel = ablage._spiele[p.spiel]
    jetzt = ablage.uhr()
    # The hiders get the card as if they had drawn it
    async with ablage.sperre(p.spiel), ablage.pool.connection() as conn, conn.transaction():
        spiel._jetzt = (jetzt,) * 3
        spiel._mischen()
        for art, daten in (
            ("karten_gezogen", {"nr": 1, "karten": ["baumfluch-1"], "behalten": 1}),
            ("karten_gewaehlt", {"nr": 1, "karten": ["baumfluch-1"], "abgeworfen": []}),
        ):
            spiel._melde(art, team=spiel.z.runde.team, daten=daten)
        neu = await ablage._speichern(conn, p.spiel, spiel)
    ablage.beobachter(p.spiel, neu)
    assert (await p.a.tue("karte_spielen", karte="baumfluch-1"))["ok"]
    await p.b.bis(lambda: p.b.sicht["runde"]["flueche"])
    assert (await p.b.tue("frage_stellen", art="foto", parameter={"motiv": "baum"}))["fehler"] == "fluch_foto"
    pfad = f"/v1/spiele/{p.spiel}/fotos/fluch"
    params = {"runde": 1, "nr": 1, "id": str(uuid.uuid4())}

    async def senden(uid="u2", **mehr):
        inhalt = bild() + (b"x" * 70_000 if mehr.pop("gross", False) else b"")
        return await p.frage("POST", pfad, uid, params=params | mehr, content=inhalt)

    for uid, mehr in (("u1", {}), ("u2", {"nr": 2}), ("u2", {"runde": 2})):
        antwort = await senden(uid, **mehr)
        assert (antwort.status_code, antwort.json()["fehler"]) == (409, "kein_fluch")
    fremd(p)
    assert (await senden("u3")).json()["fehler"] == "nicht_dabei"
    assert (await senden(gross=True)).status_code == 204  # larger than other requests may be
    assert (await senden()).status_code == 204  # again after a lost answer
    await p.a.bis(lambda: "fluch_beendet" in p.a.arten())
    [ende] = [e["daten"] for e in p.a.liste if e["art"] == "fluch_beendet"]
    assert dateien(p) == [f"{ende['foto']['foto']}.jpg"]
    antwort = await p.frage("GET", f"/v1/spiele/{p.spiel}/fotos/{ende['foto']['foto']}", "u1")
    assert antwort.status_code == 200
    assert (await p.b.tue("frage_stellen", art="foto", parameter={"motiv": "baum"}))["ok"]
