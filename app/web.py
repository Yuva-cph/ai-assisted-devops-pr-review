import logging
import math
import time

from flask import Flask, g, jsonify, render_template, request
from werkzeug.exceptions import HTTPException, InternalServerError

from app.calculator import average, calculate

app = Flask(__name__)
if app.logger.level == logging.NOTSET:
    app.logger.setLevel(logging.INFO)

OPERATIONS = {"add", "subtract", "multiply", "divide"}


@app.before_request
def start_request_timer():
    g.request_started_at = time.perf_counter()


@app.after_request
def log_request(response):
    started_at = getattr(g, "request_started_at", None)
    duration_ms = (
        (time.perf_counter() - started_at) * 1000 if started_at is not None else 0
    )
    app.logger.info(
        "request method=%s path=%s status=%d duration_ms=%.2f",
        request.method,
        request.path,
        response.status_code,
        duration_ms,
    )
    return response


@app.errorhandler(Exception)
def log_unexpected_exception(error):
    if isinstance(error, HTTPException) and error.code is not None and error.code < 500:
        return error

    app.logger.exception(
        "Unhandled request exception method=%s path=%s",
        request.method,
        request.path,
    )
    if isinstance(error, HTTPException):
        return error
    return InternalServerError()


def _parse_number(value):
    try:
        return int(value)
    except ValueError:
        number = float(value)
        if not math.isfinite(number):
            raise ValueError("Number must be finite")
        return number


def _render_page(result=None, error=None):
    return render_template("index.html", result=result, error=error)


@app.get("/")
def index():
    return _render_page()


@app.get("/healthz")
def healthz():
    return jsonify(status="ok")


@app.post("/calculate")
def calculate_route():
    operation = request.form.get("operation", "")
    if operation not in OPERATIONS:
        return _render_page(error="Unsupported operation")

    try:
        a = _parse_number(request.form.get("a", ""))
        b = _parse_number(request.form.get("b", ""))
    except ValueError:
        return _render_page(error="Enter valid finite numbers for both operands.")

    try:
        result = calculate(operation, a, b)
    except (ZeroDivisionError, ValueError) as exc:
        return _render_page(error=str(exc))

    return _render_page(result=result)


@app.post("/average")
def average_route():
    raw_numbers = request.form.get("numbers", "").strip()
    try:
        numbers = (
            [_parse_number(item.strip()) for item in raw_numbers.split(",")]
            if raw_numbers
            else []
        )
    except ValueError:
        return _render_page(
            error="Enter a comma-separated list of valid finite numbers."
        )

    try:
        result = average(numbers)
    except ValueError as exc:
        return _render_page(error=str(exc))

    return _render_page(result=result)
