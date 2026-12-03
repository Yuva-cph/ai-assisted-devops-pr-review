# Repository guidance

## Project overview

This repository is a small Python calculator demo used to demonstrate an AI-assisted pull request review and GitHub Actions regression workflow.

- `app/calculator.py` contains the implementation.
- `tests/test_calculator.py` contains pytest tests for operation dispatch and edge cases.
- `.github/workflows/ci.yml` defines the only automated build.
- `AI_REVIEW.md` records a historical AI code-review report and the regression defects it identified.

The public entry point is `calculate(operation, a, b)`. It dispatches to `add`, `subtract`, `multiply`, and `divide`; unsupported operations raise `ValueError`. `average(numbers)` is a separate convenience function and raises `ValueError` for an empty list.

## Commands

The CI environment uses Python 3.11 and pytest. Install pytest in a Python environment before running tests:

```powershell
python -m pip install pytest
```

Run the full suite:

```powershell
python -m pytest tests/ -v
```

Run one test file:

```powershell
python -m pytest tests/test_calculator.py -v
```

Run one test by name:

```powershell
python -m pytest tests/test_calculator.py::test_division_preserves_decimal_precision -v
```

There is no application build step, package manifest, formatter configuration, or lint command in the repository.

## Testing conventions

- Tests use pytest directly; imports should follow the existing `from app.calculator import ...` pattern.
- Add edge-case and regression coverage beside the existing tests in `tests/test_calculator.py`.
- Use `pytest.raises` for expected exceptions and `pytest.approx` for floating-point comparisons.
- Preserve division by zero as `ZeroDivisionError` and empty-average input as `ValueError` unless the API contract is intentionally changed.

## CI behavior

GitHub Actions runs only for pushes and pull requests targeting `main`. The workflow:

1. Uses Python 3.11.
2. Installs pytest.
3. Runs `python -m pytest tests/ -v`.

## Workflow guidelines

- Default to read-only analysis unless the user explicitly authorizes file changes or command execution.
- Never modify application or repository files unless the current task explicitly requests it.
- Never run tests locally. GitHub Actions must execute tests.
- Never execute commands unless the current task explicitly requests it.
- Never commit, push, merge, or deploy without explicit approval.
- Convert requirements into concrete issues with a clear scope, relevant background, acceptance criteria, and test considerations.
- Analyse the existing architecture across `app/`, `tests/`, and `.github/workflows/` before recommending or implementing changes.
- Generate focused pytest regression tests for defects or behavior changes, placing them in `tests/test_calculator.py` unless the project structure later requires another test location.
- Review code changes and pull requests against the architecture, existing behavior, edge cases, test coverage, and CI configuration.
- Diagnose GitHub Actions failures by correlating workflow configuration, the failing job or step, and relevant test or application code.
