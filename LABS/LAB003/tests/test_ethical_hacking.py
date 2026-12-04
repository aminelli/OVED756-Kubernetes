import shutil
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest


POWERSHELL = shutil.which("powershell.exe")
SCRIPT = Path(__file__).resolve().parents[1] / "ethical-hacking" / "simulate.ps1"
pytestmark = pytest.mark.skipif(not POWERSHELL, reason="Windows PowerShell is required")


def run_probe(mock_body, arguments):
    script = str(SCRIPT).replace("'", "''")
    command = f"""
$ErrorActionPreference = 'Stop'
function global:kubectl {{
    process {{
        $call = $args -join ' '
        $global:LASTEXITCODE = 0
        {mock_body}
    }}
}}
& '{script}' -Context test-context {arguments}
if ($null -ne $LASTEXITCODE) {{ exit $LASTEXITCODE }}
"""
    return subprocess.run(
        [POWERSHELL, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", command],
        capture_output=True,
        text=True,
        timeout=30,
    )


AUTHORIZATION = "-Execute -Authorization 'SIMULATE ecommerce ON test-context'"
NAMESPACE = "if ($call -match 'get namespace ecommerce') { 'namespace/ecommerce'; return }"


def test_preview_and_wrong_authorization_do_not_probe():
    mock = "throw 'kubectl must not run'"
    preview = run_probe(mock, "-Scenario rbac")
    assert preview.returncode == 0
    assert "Preview only" in preview.stdout
    denied = run_probe(mock, "-Scenario rbac -Execute -Authorization 'wrong'")
    assert denied.returncode != 0
    assert "No probes were performed" in denied.stderr
    assert "kubectl must not run" not in denied.stderr


def test_rbac_distinguishes_authorization_from_inconclusive():
    mock = NAMESPACE + """
if ($call -match 'get secrets') { 'yes'; return }
if ($call -match 'create pods' -and $call -match '--subresource=exec') {
    'no'; $global:LASTEXITCODE = 1; return
}
if ($call -match 'create pods' -and $call -notmatch '--subresource=exec') {
    'forbidden'; $global:LASTEXITCODE = 1; return
}
'no'; $global:LASTEXITCODE = 1
"""
    result = run_probe(mock, f"-Scenario rbac {AUTHORIZATION}")
    assert result.returncode == 2, result.stderr
    assert "rbac get secrets: FINDING" in result.stdout
    assert "rbac create pods: INCONCLUSIVE" in result.stdout
    assert "rbac create pods/exec: EXPECTED" in result.stdout


@pytest.mark.parametrize(
    ("backend", "frontend", "code", "text"),
    [
        ("DNS_ERROR", "REACHABLE", 2, "frontend test skipped"),
        ("REACHABLE", "REACHABLE", 1, "network frontend -> MySQL: FINDING"),
        ("REACHABLE", "TIMEOUT", 0, "not proof of NetworkPolicy enforcement"),
    ],
)
def test_network_probe_requires_baseline_and_reports_observations(backend, frontend, code, text):
    mock = NAMESPACE + f"""
if ($call -match 'deployment/backend') {{ '{backend}'; return }}
if ($call -match 'deployment/frontend') {{ '{frontend}'; return }}
throw 'Unexpected kubectl call'
"""
    result = run_probe(mock, f"-Scenario network {AUTHORIZATION}")
    assert result.returncode == code, result.stderr
    assert text in result.stdout
    if backend != "REACHABLE":
        assert "network frontend -> MySQL" not in result.stdout


class DemoHandler(BaseHTTPRequestHandler):
    admin_status = 401

    def do_GET(self):
        if self.path == "/api/items":
            self.send_response(200)
        elif self.path == "/admin/":
            self.send_response(302)
            self.send_header("Location", "/admin/login")
        else:
            self.send_response(self.admin_status)
        self.end_headers()

    def log_message(self, *_):
        pass


@pytest.mark.parametrize(("status", "code"), [(401, 0), (200, 1), (500, 2)])
def test_anonymous_web_responses(status, code):
    handler = type("Handler", (DemoHandler,), {"admin_status": status})
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        result = run_probe(
            NAMESPACE + "throw 'Unexpected kubectl call'",
            f"-Scenario web -ProxyPort {server.server_port} {AUTHORIZATION}",
        )
        assert result.returncode == code, result.stderr
        assert f"findings={3 if status == 200 else 0}" in result.stdout
        if status == 500:
            assert "INCONCLUSIVE" in result.stdout
    finally:
        server.shutdown()
        server.server_close()
        thread.join()
