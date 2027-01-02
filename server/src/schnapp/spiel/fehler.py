"""Reasons why the engine refuses an action: stable code plus German text for people."""

from __future__ import annotations

TEXTE = {
    "aktion_unbekannt": "Das geht hier nicht.",
    "nur_gastgeber": "Das kann nur der Host.",
    "nur_verstecker": "Das kann nur das Team, das sich versteckt.",
    "nur_sucher": "Das kann nur ein Team, das sucht.",
    "nicht_dabei": "Du bist in diesem Spiel nicht dabei.",
    "kein_team": "Du bist noch in keinem Team.",
    "team_unbekannt": "Dieses Team gibt es nicht (mehr).",
    "name_vergeben": "So heißt schon ein anderes Team.",
    "farbe_vergeben": "Diese Farbe hat schon ein anderes Team.",
    "falsche_phase": "Das geht gerade nicht.",
    "uhr_steht": "Das Spiel steht gerade still.",
    "zu_wenige_teams": "Dafür sind noch nicht genug Teams dabei.",
    "reihenfolge_ungueltig": "Jedes Team muss genau einmal in der Reihenfolge stehen.",
    "regeln_gesperrt": "Die Regeln lassen sich nur zwischen zwei Runden ändern.",
    "regeln_ungueltig": "Diese Einstellung ist nicht möglich.",
    "zone_zu_gross": "Die Versteckzone ist für dieses Spielgebiet zu groß.",
    "halte_laden": "Die Haltestellen in eurem Gebiet werden noch geladen. Versucht es gleich noch einmal"
    " oder erlaubt die Mitte überall.",
    "halte_unerreichbar": "Die Haltestellen in eurem Gebiet lassen sich gerade nicht abrufen. Wir versuchen"
    " es weiter. Erlaubt die Mitte überall, wenn ihr nicht warten wollt.",
    "halte_fehlen": "In eurem Gebiet kennen wir keine passenden Haltestellen. Erlaubt die Mitte überall"
    " oder wählt ein anderes Gebiet.",
    "zu_spaet": "Bis zum Spielende bleibt zu wenig Zeit.",
    "nachtruhe": "Während der Nachtruhe geht das nicht.",
    "ort_fehlt": "Dafür fehlt der Standort.",
    "anderes_handy": "Für euer Team ortet gerade ein anderes Handy.",
    "nicht_im_team": "Diese Person ist nicht in deinem Team.",
    "standort_sprung": "Dieser Standort passt nicht zu eurem letzten.",
    "ort_nicht_erlaubt": "An diesem Ort ist das nicht erlaubt.",
    "absetzen_ausserhalb": "Absetzen könnt ihr nur in eurem Spielgebiet.",
    "absetzen_gebiet_alt": "„Sucher absetzen“ geht in diesem älteren Spiel nicht. "
    "Lege dafür ein neues Spiel an und wähle das Gebiet neu.",
    "absetzen_fest": "Das Absetzen lässt sich nicht mehr zurücknehmen.",
    "ausserhalb_zone": "Dieser Ort liegt nicht in eurer Versteckzone.",
    "frage_offen": "Eure letzte Frage ist noch offen.",
    "frage_unbekannt": "Diese Frage gibt es in diesem Spiel nicht.",
    "frage_unmoeglich": "Diese Frage lässt sich gerade nicht beantworten. Sie kostet nichts.",
    "ort_ungenau": "Dein Standort ist dafür gerade zu ungenau. Versuch es im Freien noch einmal.",
    "orte_laden": "Die Orte in eurem Gebiet werden noch geladen. Versucht es gleich noch einmal.",
    "orte_fehlen": "Davon gibt es in eurem Gebiet zu wenige.",
    "orte_zu_weit": "In dieser Reichweite gibt es davon zu wenige.",
    "nicht_im_kleinen": "Diese Frage gibt es im kleinen Spiel nicht.",
    "thermometer_start": "Startet zuerst das Thermometer.",
    "thermometer_kurz": "Ihr seid dafür noch nicht weit genug vom Start entfernt.",
    "schon_gefragt": "Diese Frage gibt es nur einmal pro Runde.",
    "fahrplan_fehlt": "Die Fahrpläne sind gerade nicht erreichbar. Versucht es später noch einmal, das kostet"
    " nichts.",
    "fahrplan_unvollstaendig": "Für diese Gegend fehlen Fahrpläne. Deshalb gibt es diese Frage in dieser"
    " Runde nicht, sie kostet nichts.",
    "reichweite_alles": "In eurem Gebiet war fast alles erreichbar. Die Frage würde nichts ausschließen und"
    " kostet nichts.",
    "reichweite_aus": "Diese Frage ist gerade abgeschaltet.",
    "reichweite_auto": "Mit dem Auto ist fast alles erreichbar. Deshalb gibt es diese Frage hier nicht.",
    "reichweite_umzug": "Die Zone wurde gewechselt. Seitdem sagt die Versteckzeit nichts mehr aus.",
    "keine_frage": "Diese Frage ist nicht mehr offen.",
    "antwort_fest": "Diese Antwort steht schon fest und lässt sich nicht ändern.",
    "foto_fehlt": "Dafür braucht es ein Foto.",
    "hand_voll": "Ihr habt schon so viele Karten wie erlaubt.",
    "karte_fehlt": "Diese Karte habt ihr nicht.",
    "karte_aus": "Diese Karte ist gerade abgeschaltet. Ihr könnt sie ablegen.",
    "karte_bleibt": "Diese Karte spielt ihr nicht aus. Sie zählt, wenn ihr sie am Ende noch habt.",
    "karten_waehlen": "Wählt zuerst aus, um welche anderen Karten es geht.",
    "keine_ziehung": "Aus diesen Karten habt ihr schon gewählt.",
    "zu_viele_karten": "So viele Karten dürft ihr davon nicht behalten.",
    "fund_offen": "Klärt zuerst, ob ihr gefunden seid.",
    "keine_andere_frage": "Gerade ist keine andere Frage möglich.",
    "team_waehlen": "Wählt zuerst ein Team aus, das sucht.",
    "fluch_trifft_nicht": "Dieser Fluch passt hier nicht. Wählt ein anderes Team oder legt die Karte ab.",
    "fluch_sperrt": "Ein Fluch liegt auf euch: Ihr könnt gerade keine Frage stellen.",
    "fluch_foto": "Ein Fluch liegt auf euch: Schickt zuerst das Foto, dann könnt ihr wieder fragen.",
    "kein_fluch": "Diesen Fluch gibt es nicht mehr.",
    "schon_gemeldet": "Das habt ihr schon gemeldet.",
    "fund_zu_spaet": "Ein anderes Team war schneller, eure Meldung kommt zu spät.",
    "kein_fund": "Dazu gibt es keine offene Meldung.",
    "noch_warten": "Bitte wartet noch kurz, bis ihr das entscheiden könnt.",
    "gastgeber_da": "Der Host ist noch erreichbar.",
    "veraltet": "Das kam zu spät an und zählt nicht mehr.",
    "kein_notfall": "Es läuft kein Notfall.",
    "chat_voll": "Dieser Chat ist voll.",
}


class Abgelehnt(Exception):
    """The action is not possible; the state is unchanged."""

    def __init__(self, code: str):
        super().__init__(code)
        self.code = code
        self.meldung = TEXTE[code]
