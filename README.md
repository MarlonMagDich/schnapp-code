# Schnapp

App für iPhone und Android, mit der Freundesgruppen draußen Verstecken spielen. Kostenlos und ohne Werbung.

- `app/`: the app (Flutter)
- `server/`: the game server (Python, FastAPI, PostgreSQL). Checks: `uv sync && uv run pytest`

This is a copy of the code that runs, published with every release; the work happens elsewhere, so pull requests
cannot be merged here. Contact: see https://schnapp.marlonmagdich.de

## Data and services

- Map: © OpenStreetMap contributors (https://www.openstreetmap.org/copyright), OpenMapTiles, OpenFreeMap
- Timetables: Transitous (https://transitous.org/sources/)
- Font: Overpass, SIL Open Font License (`app/schrift/OFL.txt`)

## Licence

GNU Affero General Public License, version 3 or later (`LICENSE`). Copyright (C) 2026 the authors of Schnapp.
