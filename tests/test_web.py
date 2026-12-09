import logging

import pytest

from app.web import app


@pytest.fixture
def client():
    app.config.update(TESTING=True)
    return app.test_client()


def test_home_page_shows_calculator_and_average_forms(client):
    response = client.get("/")

    assert response.status_code == 200
    assert b"/calculate" in response.data
    assert b"/average" in response.data


def test_healthz_returns_ok(client):
    response = client.get("/healthz")

    assert response.status_code == 200
    assert response.json == {"status": "ok"}


@pytest.mark.parametrize(
    ("operation", "a", "b", "expected"),
    [
        ("add", "7", "5", "12"),
        ("subtract", "7", "5", "2"),
        ("multiply", "7", "5", "35"),
        ("divide", "7", "2", "3.5"),
    ],
)
def test_calculate_route_dispatches_operations(client, operation, a, b, expected):
    response = client.post(
        "/calculate", data={"operation": operation, "a": a, "b": b}
    )

    assert response.status_code == 200
    assert f"Result: {expected}".encode() in response.data


@pytest.mark.parametrize(
    ("a", "b", "expected"),
    [
        ("-10", "4", "-2.5"),
        ("10", "-4", "-2.5"),
        ("-10", "-4", "2.5"),
    ],
)
def test_calculate_route_handles_negative_fractional_values(client, a, b, expected):
    response = client.post(
        "/calculate", data={"operation": "divide", "a": a, "b": b}
    )

    assert f"Result: {expected}".encode() in response.data


@pytest.mark.parametrize(
    ("operation", "a", "b", "expected"),
    [
        ("add", "-1.5", "2.25", "0.75"),
        ("subtract", "-1.5", "2.25", "-3.75"),
        ("multiply", "-1.5", "2.25", "-3.375"),
    ],
)
def test_calculate_route_handles_negative_fractional_values_for_other_operations(
    client, operation, a, b, expected
):
    response = client.post(
        "/calculate", data={"operation": operation, "a": a, "b": b}
    )

    assert response.status_code == 200
    assert f"Result: {expected}".encode() in response.data


@pytest.mark.parametrize("divisor", ["0", "0.0", "-0.0"])
def test_calculate_route_displays_division_by_zero_error(client, divisor):
    response = client.post(
        "/calculate", data={"operation": "divide", "a": "10", "b": divisor}
    )

    assert b"Cannot divide by zero" in response.data


def test_average_route_displays_result(client):
    response = client.post("/average", data={"numbers": "2, 4, 6"})

    assert b"Result: 4.0" in response.data


def test_average_route_displays_empty_list_error(client):
    response = client.post("/average", data={"numbers": ""})

    assert b"Cannot calculate average of an empty list" in response.data


def test_average_route_rejects_invalid_number(client):
    response = client.post("/average", data={"numbers": "2, bad, 6"})

    assert b"comma-separated list of valid finite numbers" in response.data


def test_calculate_route_rejects_invalid_operation(client):
    response = client.post(
        "/calculate", data={"operation": "power", "a": "2", "b": "3"}
    )

    assert b"Unsupported operation" in response.data


def test_calculate_route_rejects_invalid_number(client):
    response = client.post(
        "/calculate", data={"operation": "add", "a": "bad", "b": "3"}
    )

    assert b"Enter valid finite numbers for both operands" in response.data


def test_request_logging_includes_context_without_submitted_values(client, caplog):
    first_value = "739187"
    second_value = "284619"
    query_secret = "query-secret"

    with caplog.at_level(logging.INFO, logger=app.logger.name):
        response = client.post(
            f"/calculate?token={query_secret}",
            data={"operation": "add", "a": first_value, "b": second_value},
        )

    assert response.status_code == 200
    request_records = [
        record
        for record in caplog.records
        if record.getMessage().startswith("request method=")
    ]
    assert len(request_records) == 1
    message = request_records[0].getMessage()
    assert request_records[0].levelname == "INFO"
    assert request_records[0].created > 0
    assert "method=POST" in message
    assert "path=/calculate" in message
    assert "status=200" in message
    assert "duration_ms=" in message
    assert query_secret not in caplog.text
    assert first_value not in caplog.text
    assert second_value not in caplog.text


@pytest.mark.parametrize(
    ("path", "data", "expected_message"),
    [
        (
            "/calculate",
            {"operation": "add", "a": "invalid", "b": "3"},
            b"Enter valid finite numbers for both operands",
        ),
        (
            "/calculate",
            {"operation": "divide", "a": "10", "b": "0"},
            b"Cannot divide by zero",
        ),
        (
            "/calculate",
            {"operation": "power", "a": "2", "b": "3"},
            b"Unsupported operation",
        ),
        (
            "/average",
            {"numbers": ""},
            b"Cannot calculate average of an empty list",
        ),
    ],
)
def test_invalid_input_is_not_logged_as_an_unexpected_exception(
    client, caplog, path, data, expected_message
):
    with caplog.at_level(logging.ERROR, logger=app.logger.name):
        response = client.post(path, data=data)

    assert response.status_code == 200
    assert expected_message in response.data
    assert not [record for record in caplog.records if record.levelno >= logging.ERROR]


def test_unexpected_exception_is_logged_with_traceback(client, monkeypatch, caplog):
    def raise_unexpected_error():
        raise RuntimeError("test-only failure")

    monkeypatch.setitem(app.view_functions, "healthz", raise_unexpected_error)

    with caplog.at_level(logging.ERROR, logger=app.logger.name):
        response = client.get("/healthz")

    assert response.status_code == 500
    error_records = [
        record
        for record in caplog.records
        if record.getMessage().startswith("Unhandled request exception")
    ]
    assert len(error_records) == 1
    assert error_records[0].exc_info is not None
    assert error_records[0].exc_info[0] is RuntimeError
    assert "method=GET path=/healthz" in error_records[0].getMessage()
    assert "test-only failure" in caplog.text
