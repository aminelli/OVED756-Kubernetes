import os

from flask import Flask, jsonify
from flask_wtf.csrf import CSRFProtect
from monitoring.instrumentation import configure_metrics

csrf = CSRFProtect()


def create_app(test_config=None):
    app = Flask(__name__)
    app.config.from_mapping(
        SECRET_KEY=os.environ.get("FLASK_SECRET_KEY"),
        BACKEND_URL=os.environ.get("BACKEND_URL", "http://127.0.0.1:8000").rstrip("/"),
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Lax",
        SESSION_COOKIE_SECURE=os.environ.get("COOKIE_SECURE", "false").lower() == "true",
        WTF_CSRF_TIME_LIMIT=3600,
    )
    if test_config is not None:
        app.config.update(test_config)
    if not app.config.get("SECRET_KEY"):
        raise RuntimeError("FLASK_SECRET_KEY must be configured")

    csrf.init_app(app)
    from .routes import web

    app.register_blueprint(web)

    @app.get("/health")
    def health():
        return jsonify(status="ok")

    configure_metrics(app)
    return app
