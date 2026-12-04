import os

from flask import Flask, jsonify
from flask_jwt_extended import JWTManager
from flask_sqlalchemy import SQLAlchemy
from sqlalchemy import text
from sqlalchemy.engine import URL
from monitoring.instrumentation import configure_metrics

db = SQLAlchemy()
jwt = JWTManager()


def create_app(test_config=None):
    app = Flask(__name__)
    app.config.from_mapping(
        JWT_SECRET_KEY=os.environ.get("JWT_SECRET_KEY"),
        SQLALCHEMY_TRACK_MODIFICATIONS=False,
        SQLALCHEMY_ENGINE_OPTIONS={"pool_pre_ping": True},
    )

    if test_config is not None:
        app.config.update(test_config)
    else:
        required = ("DB_HOST", "DB_NAME", "DB_USER", "DB_PASSWORD")
        missing = [key for key in required if not os.environ.get(key)]
        if missing:
            raise RuntimeError("Missing required environment variables: " + ", ".join(missing))
        if not app.config["JWT_SECRET_KEY"]:
            raise RuntimeError("JWT_SECRET_KEY must be configured")
        app.config["SQLALCHEMY_DATABASE_URI"] = URL.create(
            "mysql+pymysql",
            username=os.environ["DB_USER"],
            password=os.environ["DB_PASSWORD"],
            host=os.environ["DB_HOST"],
            port=int(os.environ.get("DB_PORT", "3306")),
            database=os.environ["DB_NAME"],
            query={"charset": "utf8mb4"},
        )

    if not app.config.get("SQLALCHEMY_DATABASE_URI"):
        raise RuntimeError("SQLALCHEMY_DATABASE_URI must be configured")
    if not app.config.get("JWT_SECRET_KEY"):
        raise RuntimeError("JWT_SECRET_KEY must be configured")

    db.init_app(app)
    jwt.init_app(app)

    from .routes import api

    app.register_blueprint(api, url_prefix="/api")

    @app.get("/health/live")
    def live():
        return jsonify(status="ok")

    @app.get("/health/ready")
    def ready():
        try:
            db.session.execute(text("SELECT 1"))
        except Exception:
            app.logger.exception("Database readiness check failed")
            return jsonify(status="unavailable"), 503
        return jsonify(status="ok")

    from .cli import create_admin

    app.cli.add_command(create_admin)
    configure_metrics(app)
    return app
