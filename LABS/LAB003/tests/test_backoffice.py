from urllib.parse import urlsplit

import requests

from backend.app import db
from backend.app.models import User
from backoffice.app import create_app
import backoffice.app.routes as routes


def backoffice_client(backend_app, backend_client, monkeypatch, csrf=False):
    with backend_app.app_context():
        admin = User(email="admin@example.test", role="admin")
        admin.set_password("correct-horse-42")
        db.session.add(admin)
        db.session.commit()

    def request_backend(method, url, headers, timeout, **kwargs):
        response = backend_client.open(urlsplit(url).path, method=method, headers=headers, **kwargs)
        return type("Response", (), {
            "status_code": response.status_code,
            "ok": response.status_code < 400,
            "json": lambda self: response.get_json(),
        })()

    monkeypatch.setattr(routes.requests, "request", request_backend)
    app = create_app({
        "TESTING": True,
        "SECRET_KEY": "backoffice-test-key",
        "BACKEND_URL": "http://backend",
        "WTF_CSRF_ENABLED": csrf,
    })
    return app.test_client()


def test_admin_backoffice_catalog_users_and_orders(backend_app, backend_client, monkeypatch):
    client = backoffice_client(backend_app, backend_client, monkeypatch)
    assert client.get("/admin/items").status_code == 302
    backend_client.post("/api/auth/register", json={"email": "buyer@example.test", "password": "correct-horse-42"})
    denied = client.post("/admin/login", data={"email": "buyer@example.test", "password": "correct-horse-42"})
    assert b"Administrator access is required" in denied.data
    assert client.post("/admin/login", data={"email": "admin@example.test", "password": "correct-horse-42"}).status_code == 302

    response = client.post("/admin/items/new", data={"name": "Office item", "description": "Demo", "price": "12.50", "stock": "4"})
    assert response.status_code == 302
    assert b"Office item" in client.get("/admin/items").data
    response = client.post("/admin/items/2/edit", data={"name": "Office item", "description": "Demo", "price": "12.50", "stock": "4"})
    assert response.status_code == 302
    assert b"Office item" not in backend_client.get("/api/items").data
    assert b"buyer@example.test" in client.get("/admin/users").data
    assert client.get("/admin/orders").status_code == 200

    with backend_app.app_context():
        admin = db.session.execute(db.select(User).where(User.email == "admin@example.test")).scalar_one()
        admin.role = "customer"
        db.session.commit()
    assert client.get("/admin/items").status_code == 302


def test_backoffice_rejects_missing_csrf_and_surfaces_backend_failure(backend_app, backend_client, monkeypatch):
    client = backoffice_client(backend_app, backend_client, monkeypatch, csrf=True)
    assert client.post("/admin/login", data={"email": "admin@example.test", "password": "correct-horse-42"}).status_code == 400

    def unavailable(*args, **kwargs):
        raise requests.ConnectionError("unavailable")

    monkeypatch.setattr(routes.requests, "request", unavailable)
    with client.session_transaction() as state:
        state["access_token"] = "token"
    assert client.get("/admin/items").status_code == 503
