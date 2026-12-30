import base64
import json
from pathlib import Path

import pytest

from schnapp.app import create_app
from schnapp.settings import Settings, SettingsError

ENV = {"SCHNAPP_DATABASE_URL": "postgresql://u:geheim@/db", "SCHNAPP_PHOTO_DIR": "/tmp/fotos"}


def test_reads_only_the_environment():
    s = Settings.from_env({**ENV, "SCHNAPP_POOL_SIZE": "3", "SCHNAPP_FIREBASE_PROJECT": " schnapp-x "})
    assert (s.photo_dir, s.pool_size, s.firebase_project) == (Path("/tmp/fotos"), 3, "schnapp-x")
    assert s.firebase_service_account is None


@pytest.mark.parametrize("name", list(ENV))
def test_missing_variable_is_named(name):
    with pytest.raises(SettingsError, match=name):
        Settings.from_env({k: v for k, v in ENV.items() if k != name})


@pytest.mark.parametrize("value", ["0", "-1", "viele", "²"])
def test_invalid_number(value):
    with pytest.raises(SettingsError, match="POOL_SIZE"):
        Settings.from_env({**ENV, "SCHNAPP_POOL_SIZE": value})


def test_password_not_in_repr():
    assert "geheim" not in repr(Settings.from_env(ENV))


def test_no_public_api_description():
    app = create_app(Settings.from_env(ENV))
    assert app.openapi_url is None and app.docs_url is None


def test_service_account_names_the_project():
    account = {"project_id": "schnapp-x", "private_key": "geheim"}
    encoded = base64.b64encode(json.dumps(account).encode()).decode()
    s = Settings.from_env({**ENV, "SCHNAPP_FIREBASE_SERVICE_ACCOUNT": encoded})
    assert (s.firebase_project, s.firebase_service_account) == ("schnapp-x", account)
    assert "geheim" not in repr(s)


@pytest.mark.parametrize("value", ["{}", "e30=", "W10="])
def test_broken_service_account(value):
    with pytest.raises(SettingsError, match="FIREBASE_SERVICE_ACCOUNT"):
        Settings.from_env({**ENV, "SCHNAPP_FIREBASE_SERVICE_ACCOUNT": value})
