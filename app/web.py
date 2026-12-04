import math

from flask import Flask, jsonify, render_template, request

from app.calculator import average, calculate

app = Flask(__name__)
OPERATIONS = {"add", "subtract", "multiply", "divide"}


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
