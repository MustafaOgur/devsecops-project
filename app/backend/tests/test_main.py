from unittest.mock import MagicMock

from fastapi.testclient import TestClient

from app import main


def test_shutdown_disposes_database_engine(monkeypatch):
    engine = MagicMock()
    monkeypatch.setattr(main, "engine", engine)

    # with bloğu uygulamanın açılış ve kapanış adımlarını (lifespan) çalıştırır
    with TestClient(main.app):
        engine.dispose.assert_not_called()

    engine.dispose.assert_called_once()
