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
