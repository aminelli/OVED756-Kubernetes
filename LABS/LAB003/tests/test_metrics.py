from prometheus_client import generate_latest
from urllib.request import urlopen

from backend.app import create_app as backend_app
from backoffice.app import create_app as backoffice_app
from frontend.app import create_app as frontend_app
import monitoring.instrumentation as instrumentation


def test_metrics_are_isolated_and_use_route_templates(monkeypatch):
    registries = []
    monkeypatch.setattr(
        instrumentation, "start_http_server",
        lambda port, addr, registry: registries.append(registry),
    )
    configs = [
        (backend_app, {"SQLALCHEMY_DATABASE_URI": "sqlite://", "JWT_SECRET_KEY": "test-key", "TESTING": True}),
        (frontend_app, {"SECRET_KEY": "test-key", "TESTING": True}),
        (backoffice_app, {"SECRET_KEY": "test-key", "TESTING": True}),
    ]
    for factory, config in configs:
        app = factory({**config, "METRICS_ENABLED": True})
        client = app.test_client()
        client.get("/does-not-exist/secret-id")
        client.post("/unknown")
        payload = generate_latest(registries[-1]).decode()
        assert 'route="unmatched"' in payload
        assert "secret-id" not in payload
        assert 'status="404"' in payload
    assert len(registries) == 3


def test_metrics_count_csrf_rejection_without_breaking_response(monkeypatch):
    registries = []
    monkeypatch.setattr(
        instrumentation, "start_http_server",
        lambda port, addr, registry: registries.append(registry),
    )
    app = frontend_app({"TESTING": True, "SECRET_KEY": "test-key", "METRICS_ENABLED": True})
    response = app.test_client().post("/login", data={})
    assert response.status_code == 400
    assert 'status="400"' in generate_latest(registries[0]).decode()


def test_metrics_are_available_on_a_separate_http_port(monkeypatch):
    servers = []
    start_server = instrumentation.start_http_server

    def start_ephemeral(port, addr, registry):
        server, thread = start_server(0, addr="127.0.0.1", registry=registry)
        servers.append(server)
        return server, thread

    monkeypatch.setattr(instrumentation, "start_http_server", start_ephemeral)
    app = frontend_app({"TESTING": True, "SECRET_KEY": "test-key", "METRICS_ENABLED": True})
    try:
        assert app.test_client().get("/health").status_code == 200
        with urlopen(f"http://127.0.0.1:{servers[0].server_port}/metrics", timeout=5) as response:
            metrics = response.read().decode()
        assert 'route="/health"' in metrics
        assert 'status="200"' in metrics
    finally:
        servers[0].shutdown()
        servers[0].server_close()
