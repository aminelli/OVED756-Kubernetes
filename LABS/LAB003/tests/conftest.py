import pytest

from backend.app import create_app, db
from backend.app.models import Item
from frontend.app import create_app as create_frontend_app


@pytest.fixture()
def backend_app():
    app = create_app(
        {
            "TESTING": True,
            "SQLALCHEMY_DATABASE_URI": "sqlite://",
            "JWT_SECRET_KEY": "test-key-at-least-32-bytes-long-for-jwt",
        }
    )
    with app.app_context():
        db.create_all()
        db.session.add(Item(name="Test item", description="fixture", price=10, stock=3))
        db.session.commit()
        yield app
        db.session.remove()
        db.drop_all()


@pytest.fixture()
def backend_client(backend_app):
    return backend_app.test_client()


@pytest.fixture()
def frontend_client(monkeypatch):
    app = create_frontend_app(
        {
            "TESTING": True,
            "SECRET_KEY": "test-key-not-for-production",
            "WTF_CSRF_ENABLED": False,
            "BACKEND_URL": "http://backend",
        }
    )
    return app.test_client()
