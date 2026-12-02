
import pytest

from app.calculator import calculate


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
