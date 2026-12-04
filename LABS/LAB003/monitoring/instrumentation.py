import os
import time

from flask import g, request
from prometheus_client import CollectorRegistry, Counter, Histogram, ProcessCollector, PlatformCollector, start_http_server
from prometheus_client.gc_collector import GCCollector


def configure_metrics(app):
    enabled = app.config.get("METRICS_ENABLED", os.environ.get("METRICS_ENABLED", "false").lower() == "true")
    if not enabled:
        return

    registry = CollectorRegistry()
    ProcessCollector(registry=registry)
    PlatformCollector(registry=registry)
    GCCollector(registry=registry)
    requests_total = Counter(
        "ecommerce_http_requests_total", "HTTP requests served",
        ("method", "route", "status"), registry=registry,
    )
    duration = Histogram(
        "ecommerce_http_request_duration_seconds", "HTTP request duration",
        ("method", "route"), registry=registry,
    )

    @app.before_request
    def metrics_start():
        g.metrics_started = time.monotonic()

    @app.after_request
    def metrics_record(response):
        route = request.url_rule.rule if request.url_rule else "unmatched"
        method = request.method if request.method in {"GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"} else "OTHER"
        requests_total.labels(method=method, route=route, status=str(response.status_code)).inc()
        if "metrics_started" in g:
            duration.labels(method=method, route=route).observe(time.monotonic() - g.metrics_started)
        return response

    port = int(app.config.get("METRICS_PORT", os.environ.get("METRICS_PORT", "9100")))
    start_http_server(port, addr="0.0.0.0", registry=registry)
