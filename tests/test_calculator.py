
import pytest

from app.calculator import calculate, average


def test_addition():
    assert calculate("add", 10, 5) == 15


def test_subtraction():
    assert calculate("subtract", 10, 5) == 5


def test_multiplication():
    assert calculate("multiply", 10, 5) == 50


def test_division():
    assert calculate("divide", 10, 5) == 2


@pytest.mark.parametrize("divisor", [0, 0.0, -0.0])
def test_division_by_zero(divisor):
    with pytest.raises(ZeroDivisionError) as exc_info:
        calculate("divide", 10, divisor)

    assert str(exc_info.value) == "Cannot divide by zero"


def test_invalid_operation():
    with pytest.raises(ValueError):
        calculate("power", 2, 3)

# Regression test 1: Division must preserve decimal precision
@pytest.mark.parametrize(
    ("dividend", "divisor", "expected"),
    [
        (10, 4, 2.5),
        (-10, 4, -2.5),
        (10, -4, -2.5),
        (-10, -4, 2.5),
    ],
)
def test_division_preserves_decimal_precision(dividend, divisor, expected):
    assert calculate("divide", dividend, divisor) == pytest.approx(expected)


# Regression test 2: Average must handle empty input
def test_average_empty_list():
    with pytest.raises(ValueError):
        average([])
