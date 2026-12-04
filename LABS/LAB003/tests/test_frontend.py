from unittest.mock import Mock

import frontend.app.routes as routes


def test_homepage_renders_catalog(frontend_client, monkeypatch):
    backend_response = Mock(ok=True)
    backend_response.json.return_value = {
        "items": [{"id": 1, "name": "Notebook", "description": "Demo", "price": "12.00", "stock": 2}]
    }
    monkeypatch.setattr(routes, "api_request", lambda *args, **kwargs: backend_response)

    response = frontend_client.get("/")

    assert response.status_code == 200
    assert b"Notebook" in response.data


def test_login_stores_access_token(frontend_client, monkeypatch):
    backend_response = Mock(ok=True)
    backend_response.json.return_value = {"access_token": "test-token"}
    monkeypatch.setattr(routes, "api_request", lambda *args, **kwargs: backend_response)

    response = frontend_client.post("/login", data={"email": "buyer@example.test", "password": "password"})

    assert response.status_code == 302
    with frontend_client.session_transaction() as browser_session:
        assert browser_session["access_token"] == "test-token"
