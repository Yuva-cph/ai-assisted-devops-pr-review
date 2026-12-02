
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


def test_division_by_zero():
    with pytest.raises(ZeroDivisionError):
        calculate("divide", 10, 0)


def test_invalid_operation():
    with pytest.raises(ValueError):
        calculate("power", 2, 3)

# Regression test 1: Division must preserve decimal precision
def test_division_preserves_decimal_precision():
    assert calculate("divide", 10, 4) == 2.5


# Regression test 2: Average must handle empty input
def test_average_empty_list():
    with pytest.raises(ValueError):
        average([])
