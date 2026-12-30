"""Reporting, blocking and what the admin does with it, over the real server."""

import asyncio
import uuid

import pytest
from livehilfe import Handy, bild
from test_api import firebase, settings  # noqa: F401  (fixtures)
from test_konto import HIER, leute, partie, zeile  # noqa: F401  (fixtures)

from schnapp import chat, hinweis, moderation
from schnapp.spiel.kern import Aktion


async def melden(p, art, kennung, uid="u2", grund="beleidigung", **mehr):
    daten = {"art": art, "id": str(kennung), "grund": grund} | mehr
    return await p.frage("POST", f"/v1/spiele/{p.spiel}/meldungen", uid, json=daten)


async def nachricht(p, handy, text, an="alle"):
    assert (await handy.tue("chat_senden", an=an, text=text))["ok"]
    return zeile(p.database, "SELECT id FROM messages WHERE text = %s", text)[0]


def nummer(p):
    return str(zeile(p.database, "SELECT id FROM reports ORDER BY created_at DESC LIMIT 1")[0])[:8]


async def admin(p, befehl, *meldung, **mehr):
    return await moderation.ausfuehren(p.app.state.settings, befehl, *meldung, **mehr)


async def test_only_what_one_has_seen(partie):  # noqa: F811
    p = partie
    offen, geheim = await nachricht(p, p.a, "Du Esel"), await nachricht(p, p.a, "Im Team gesagt", "team")
    assert (await melden(p, "nachricht", offen, text=" Mehrmals\u202e ")).status_code == 204
    assert (await melden(p, "nachricht", offen, grund="belaestigung")).status_code == 204  # renews it
    assert zeile(p.database, "SELECT count(*), min(reason), min(note) FROM reports") == (
        1, "belaestigung", "Mehrmals",
    )  # fmt: skip
    # Unknown, of the other team, or the own one: always the same answer
    fremd = [("nachricht", geheim, "u2"), ("nachricht", uuid.uuid4(), "u2"), ("nachricht", offen, "u1")]
    fremd += [("person", uuid.uuid4(), "u2"), ("person", p.konto["u2"], "u2"), ("foto", uuid.uuid4(), "u2")]
    for art, kennung, uid in fremd:
        antwort = await melden(p, art, kennung, uid)
        assert (antwort.status_code, antwort.json()["fehler"]) == (404, "nicht_gefunden"), art
    assert (await melden(p, "person", p.konto["u1"], grund="nur so")).status_code == 422
    # Somebody who has left can still report, but nothing said afterwards
    ablage = p.app.state.ablage
    jetzt = ablage.uhr()
    await ablage.ausfuehren(p.spiel, Aktion("verlassen", jetzt, jetzt, str(p.konto["u2"])))
    assert (await melden(p, "person", p.konto["u1"])).status_code == 204
    assert (await melden(p, "nachricht", offen)).status_code == 204


async def test_photo_only_for_those_who_see_it(partie):  # noqa: F811
    p = partie
    await p.suchen()
    assert (await p.foto(bild())).status_code == 204
    foto = zeile(p.database, "SELECT id FROM photos")[0]
    assert (await melden(p, "foto", foto, "u1")).status_code == 404  # the own one
    assert (await melden(p, "foto", foto)).status_code == 204
    n = nummer(p)
    assert "stored" in await admin(p, "show", n) and (await admin(p, "photo", n))[:2] == b"\xff\xd8"
    assert await admin(p, "remove", n) == "photo removed"
    assert (await p.frage("GET", f"/v1/spiele/{p.spiel}/fotos/{foto}", "u2")).status_code == 404
    assert list(p.app.state.settings.photo_dir.glob("*.jpg")) == []
    with pytest.raises(moderation.Fehler):
        await admin(p, "photo", n)


async def test_admin_sees_the_context_and_removes(partie):  # noqa: F811
    p = partie
    await nachricht(p, p.b, "Wo seid ihr?")
    schlimm = await nachricht(p, p.a, "Etwas Schlimmes")
    await nachricht(p, p.a, "Team Fuchs unter sich", "team")
    assert await admin(p, "list") == "no reports"
    assert (await melden(p, "nachricht", schlimm, text="Bitte ansehen")).status_code == 204
    n = nummer(p)
    assert n in await admin(p, "list") and "Schlimmes" not in await admin(p, "list")
    ganz = await admin(p, "show", n)
    assert all(s in ganz for s in ("Wo seid ihr?", ">> ", "Etwas Schlimmes", "Bitte ansehen", "Mia Muster"))
    assert "unter sich" not in ganz

    assert await admin(p, "remove", n) == "message removed"
    assert "before" in await admin(p, "remove", n)
    await p.app.state.zentrale.entfernte_melden()
    await p.b.bis(
        lambda: any(
            m["id"] == str(schlimm) and m["text"] is None
            for r in p.b.roh if r["art"] == "chat" for m in r["liste"]
        )
    )  # fmt: skip
    assert "Etwas Schlimmes" not in p.alles()
    await admin(p, "done", n)
    assert await admin(p, "list") == "no reports" and n in await admin(p, "list", alle=True)
    for falsch in ("ffffffff", "%", "abc"):
        with pytest.raises(moderation.Fehler):
            await admin(p, "show", falsch)


async def test_removes_only_in_the_game_of_the_report(partie):  # noqa: F811
    p = partie
    kennung = await nachricht(p, p.a, "Etwas Schlimmes")
    # Another game in which a phone has chosen the same id
    zeile(
        p.database,
        "WITH g AS (INSERT INTO games SELECT (jsonb_populate_record(x, jsonb_build_object("
        "'id', gen_random_uuid(), 'code', NULL))).* FROM games x WHERE id = %s RETURNING id)"
        " INSERT INTO messages (game_id, id, account_id, nr, stand, text, written_at, sent_at)"
        " SELECT g.id, m.id, m.account_id, 1, 1, 'Harmlos', now(), now() FROM g, messages m",
        p.spiel,
    )
    assert (await melden(p, "nachricht", kennung)).status_code == 204
    assert await admin(p, "remove", nummer(p)) == "message removed"
    assert zeile(p.database, "SELECT count(*), max(text), max(stand) FROM messages") == (2, "Harmlos", 2)
    assert "before" in await admin(p, "remove", nummer(p))


async def test_suspended_account(partie):  # noqa: F811
    p = partie
    assert (await melden(p, "person", p.konto["u1"], grund="gefahr")).status_code == 204
    n = nummer(p)
    with pytest.raises(moderation.Fehler, match="running game"):  # the emergency button would be gone
        await admin(p, "suspend", n)
    await admin(p, "suspend", n, trotzdem=True)
    await p.app.state.zentrale.entfernte_melden()
    await p.a._liest  # the connection has ended
    antwort = await p.frage("GET", "/v1/konto")
    assert (antwort.status_code, antwort.json()["fehler"]) == (403, "konto_gesperrt")
    assert "(suspended)" in await admin(p, "list")
    await admin(p, "lift", n)
    assert (await p.frage("GET", "/v1/konto")).status_code == 200
    await admin(p, "remove", n)
    assert (await p.frage("GET", "/v1/konto")).json()["name"] == moderation.ERSATZNAME


async def test_strangers_get_nothing(partie):  # noqa: F811
    """Somebody with an account who is in another game or none: no emergency, no place, no report."""
    p = partie
    p.firebase.users["u3"] = {"localId": "u3", "validSince": "0"}
    kennung = await nachricht(p, p.a, "Nur für uns")
    assert (await p.frage("POST", "/v1/konto", "u3", json={"ab_16": True})).status_code == 200
    await p.frage("PUT", "/v1/konto/hinweis", "u3", json={"version": hinweis.VERSION})
    assert (await p.b.tue("notfall_ausloesen", ort=HIER))["ok"]
    fremd = Handy(p.app, p.firebase.token(sub="u3"), p.spiel)
    await fremd.verbinden()
    assert fremd.fehler == "nicht_dabei"
    assert not any(s in str(fremd.roh) for s in ("notfall", "Nur für uns", str(HIER["lat"])))
    assert (await p.frage("GET", f"/v1/spiele/{p.spiel}", "u3")).status_code == 403
    for art, wen in (("nachricht", kennung), ("person", p.konto["u1"])):
        assert (await melden(p, art, wen, "u3")).status_code == 404
    assert (await melden(p, "foto", uuid.uuid4(), "u3")).status_code == 404
    assert (await p.frage("PUT", f"/v1/konto/blockiert/{p.konto['u1']}", "u3")).status_code == 404


async def test_new_disclaimer_never_refuses_the_call_for_help(partie, monkeypatch):  # noqa: F811
    p = partie
    monkeypatch.setattr(hinweis, "VERSION", hinweis.VERSION + 1)
    assert (await p.frage("GET", "/v1/konto")).json()["hinweis_faellig"] is False
    await p.a.trennen()  # restarted: signs in to the running game again
    await p.a.verbinden()
    assert (await p.a.tue("notfall_ausloesen", ort=HIER))["ok"]
    await p.b.bis(lambda: p.b.sicht["notfall"])
    assert str(p.konto["u1"]) in p.b.sicht["notfall"]["orte"]
    for handy in (p.a, p.b):
        assert (await handy.tue("notfall_zustimmen", wie="beenden"))["ok"]
    await p.b.bis(lambda: p.b.sicht["phase"] == "ende")
    assert p.b.sicht["notfall"] is None and str(p.konto["u1"]) not in p.b.sicht["orte"]
    assert (await p.frage("GET", "/v1/konto")).json()["hinweis_faellig"] is True


async def test_blocking(partie):  # noqa: F811
    p = partie
    wen = f"/v1/konto/blockiert/{p.konto['u1']}"
    assert (await p.frage("PUT", wen, "u2")).status_code == 204
    assert (await p.frage("PUT", wen, "u2")).status_code == 204
    assert (await p.frage("GET", "/v1/konto/blockiert", "u2")).json() == {
        "blockiert": [{"id": str(p.konto["u1"]), "name": "Mia Muster"}]
    }
    for wer, sieht in (("u2", True), ("u1", False)):  # the other one does not learn of it
        spieler = (await p.frage("GET", f"/v1/spiele/{p.spiel}", wer)).json()["spieler"]
        assert [s["blockiert"] for k, s in spieler.items() if k != str(p.konto[wer])] == [sieht]
    for falsch in (uuid.uuid4(), p.konto["u2"]):  # unknown, oneself
        assert (await p.frage("PUT", f"/v1/konto/blockiert/{falsch}", "u2")).status_code == 404
    assert (await p.frage("DELETE", wen, "u2")).status_code == 204
    assert (await p.frage("GET", "/v1/konto/blockiert", "u2")).json() == {"blockiert": []}


async def test_deletion_takes_reports_and_blocks_along(partie):  # noqa: F811
    p = partie
    for uid, andere in (("u1", "u2"), ("u2", "u1")):
        assert (await melden(p, "person", p.konto[andere], uid, text=f"Notiz {uid}")).status_code == 204
        assert (await p.frage("PUT", f"/v1/konto/blockiert/{p.konto[andere]}", uid)).status_code == 204
    assert (await p.frage("DELETE", "/v1/konto", "u1")).status_code == 204
    assert zeile(p.database, "SELECT count(*) FROM blocks") == (0,)
    assert zeile(p.database, "SELECT count(*), max(note), max(account_id::text) FROM reports") == (
        1, None, str(p.konto["u2"]),
    )  # fmt: skip
    assert "deleted account" in await admin(p, "show", nummer(p))


async def test_first_message_during_the_deletion_is_emptied_too(partie, monkeypatch):  # noqa: F811
    """It arrives after the messages were emptied and before the account is locked."""
    p, echt, laeufe = partie, chat.entfernen, []

    async def entfernen(conn, **was):
        zahl = await echt(conn, **was)
        laeufe.append(zahl)
        if len(laeufe) == 1:
            await nachricht(p, p.a, "Im letzten Moment")
        return zahl

    monkeypatch.setattr(chat, "entfernen", entfernen)
    async with asyncio.timeout(20):
        assert (await p.frage("DELETE", "/v1/konto", "u1")).status_code == 204
    assert laeufe == [0, 1]
    assert zeile(p.database, "SELECT count(*), max(text) FROM messages") == (1, None)


async def test_deletion_never_touches_a_game_it_has_not_locked(partie, monkeypatch):  # noqa: F811
    """The first message comes after the games were chosen and locked, before the messages are emptied.
    Emptied without the lock, the removal could share its `stand` with a message sent at the same time."""
    p, echt, laeufe = partie, chat.entfernen, []

    class Dazwischen:
        def __init__(self, conn):
            self.conn, self.zahl = conn, 0

        async def execute(self, *was):
            cursor = await self.conn.execute(*was)
            self.zahl += 1
            if self.zahl == 1 and not laeufe:
                await nachricht(p, p.a, "Im letzten Moment")
            return cursor

    async def entfernen(conn, **was):
        laeufe.append(await echt(Dazwischen(conn), **was))
        return laeufe[-1]

    monkeypatch.setattr(chat, "entfernen", entfernen)
    async with asyncio.timeout(20):
        assert (await p.frage("DELETE", "/v1/konto", "u1")).status_code == 204
    assert laeufe == [0, 1]  # left alone at first, emptied under the lock in the second round
    assert zeile(p.database, "SELECT count(*), max(text), max(stand) FROM messages") == (1, None, 2)
