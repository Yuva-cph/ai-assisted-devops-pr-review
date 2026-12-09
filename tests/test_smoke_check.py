from pathlib import Path
import subprocess
import sys
from threading import Thread

from flask import Flask, Response
from werkzeug.serving import make_server

from app.web import app
from scripts.smoke_check import main

_SMOKE_CHECK_SCRIPT = Path(__file__).resolve().parents[1] / "scripts" / "smoke_check.py"


def _start_server(flask_app):
    server = make_server("127.0.0.1", 0, flask_app, threaded=True)
    thread = Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, thread, f"http://127.0.0.1:{server.server_port}"


def _stop_server(server, thread):
    server.shutdown()
    thread.join(timeout=5)
    server.server_close()


def _run_smoke_check(base_url):
    return subprocess.run(
        [
            sys.executable,
            str(_SMOKE_CHECK_SCRIPT),
            "--base-url",
            base_url,
        ],
        capture_output=True,
        text=True,
        timeout=15,
        check=False,
    )


def test_smoke_check_verifies_the_running_application_over_http():
    server, thread, base_url = _start_server(app)
    try:
        process = _run_smoke_check(f"{base_url}/")
    finally:
        _stop_server(server, thread)

    assert process.returncode == 0
    assert "Smoke check passed" in process.stdout
    assert process.stderr == ""


def _make_failure_app(health_status, health_body, calculation_body):
    failure_app = Flask(f"smoke-check-failure-{health_status}")

    @failure_app.get("/healthz")
    def healthz():
        return Response(health_body, status=health_status, mimetype="application/json")

    @failure_app.post("/calculate")
    def calculate():
        return Response(calculation_body, mimetype="text/html")

    return failure_app


def test_smoke_check_reports_health_failure_without_response_body():
    secret_body = "private health response"
    failure_app = _make_failure_app(503, secret_body, "<p id='result'>Result: 5</p>")
    server, thread, base_url = _start_server(failure_app)
    try:
        process = _run_smoke_check(base_url)
    finally:
        _stop_server(server, thread)

    assert process.returncode != 0
    assert "GET /healthz returned HTTP 503" in process.stderr
    assert secret_body not in process.stderr
    assert "operation=add" not in process.stderr
    assert "a=2" not in process.stderr
    assert "b=3" not in process.stderr
    assert process.stdout == ""


def test_smoke_check_reports_calculation_failure_without_response_body():
    secret_body = "<p id='result'>private calculation response</p>"
    failure_app = _make_failure_app(200, '{"status":"ok"}', secret_body)
    server, thread, base_url = _start_server(failure_app)
    try:
        process = _run_smoke_check(base_url)
    finally:
        _stop_server(server, thread)

    assert process.returncode != 0
    assert (
        "POST /calculate did not return the expected calculation result"
        in process.stderr
    )
    assert secret_body not in process.stderr
    assert "operation=add" not in process.stderr
    assert "a=2" not in process.stderr
    assert "b=3" not in process.stderr
    assert process.stdout == ""


def test_smoke_check_rejects_invalid_health_json_and_non_ok_status(capsys):
    for health_body, expected_message in (
        (
            '{"status":"not-ok","detail":"private health response"}',
            "did not report status=ok",
        ),
        ("not-json private health response", "returned an invalid JSON response"),
    ):
        failure_app = _make_failure_app(
            200,
            health_body,
            "<p id='result'>Result: 5</p>",
        )
        server, thread, base_url = _start_server(failure_app)
        try:
            exit_code = main(["--base-url", base_url])
        finally:
            _stop_server(server, thread)

        output = capsys.readouterr()
        assert exit_code != 0
        assert expected_message in output.err
        assert "private health response" not in output.err
        assert output.out == ""
