# AI-Assisted Code Review and Project Guide

This document describes the repository's current calculator, web application,
Windows deployment tooling, tests, and GitHub Actions workflows. It also
preserves the original calculator review as historical context. Historical
findings below are not a statement that those defects still exist.

## Project overview

This repository demonstrates an AI-assisted review and regression workflow
around a small Python calculator. The calculator is available as a Python
module and through a Flask web application served locally with Waitress.

AI-assisted review is initiated manually. GitHub Actions runs tests and builds
the deployment artifact; it does not automatically request or perform an AI
code review. AI findings are recommendations that a developer must verify
against the code and intended API.

## Repository map

| Path | Purpose |
| --- | --- |
| `app/calculator.py` | Arithmetic functions, average calculation, and operation dispatch. |
| `app/web.py` | Flask routes, input parsing, request logging, and exception logging. |
| `app/templates/index.html` | Calculator and average forms and result/error display. |
| `scripts/Waitress.Common.ps1` | Shared Windows process, metadata, health, and locking helpers. |
| `scripts/start.ps1` | Starts Waitress, records process metadata, and waits for health readiness. |
| `scripts/status.ps1` | Verifies the managed process and its health endpoint. |
| `scripts/stop.ps1` | Stops only the verified managed Waitress process. |
| `scripts/smoke_check.py` | Makes HTTP requests to verify a running deployment. |
| `tests/test_calculator.py` | Calculator function and regression tests. |
| `tests/test_web.py` | Flask route, input, and logging tests. |
| `tests/test_smoke_check.py` | Live HTTP and smoke-check CLI tests. |
| `tests/test_waitress_scripts.ps1` | Windows lifecycle and process-safety scenarios. |
| `.github/workflows/ci.yml` | Python tests and Windows Waitress-script CI jobs. |
| `.github/workflows/package.yml` | Validates and publishes the deployable ZIP artifact. |
| `README.md` | Repository setup and local operation quickstart. |
| `DEPLOYMENT.md` | Instructions packaged as the ZIP's `README.md`. |

## Current application behavior

### Calculator module

`calculate(operation, a, b)` dispatches to `add`, `subtract`, `multiply`, and
`divide`. An unsupported operation raises `ValueError`. Division uses normal
Python true division and raises `ZeroDivisionError("Cannot divide by zero")`
for a zero divisor. `average(numbers)` raises `ValueError` for an empty
collection.

Python floating-point arithmetic is used; results that are not exact binary
fractions can have ordinary floating-point representation differences. Tests
use approximate comparisons where appropriate.

### Flask web application

The application object is `app.web:app`, served by Waitress. The routes are:

| Route | Behavior |
| --- | --- |
| `GET /` | Displays the calculator and average forms. |
| `GET /healthz` | Returns JSON `{"status": "ok"}`. |
| `POST /calculate` | Validates the operation and finite numeric operands, then renders the result or a form error. |
| `POST /average` | Parses a comma-separated list of finite numbers, then renders the result or a form error. |

Expected form-validation failures are rendered in the page and are not logged
as unexpected server exceptions. Existing calculator and health-route
responses remain the application contract.

### Request and exception logging

The Flask logger emits timestamped INFO request records with the HTTP method,
path, response status, and duration in milliseconds. It does not include query
strings or submitted form values. Unexpected exceptions are logged with
tracebacks and return a generic server error; expected client HTTP errors are
not classified as unexpected exceptions.

The application writes these records to stderr. When launched with
`scripts/start.ps1`, Waitress stdout and stderr are redirected to timestamped
files under `logs/`, including
`logs/waitress-<timestamp>.stderr.log`. The lifecycle script starts Waitress
hidden, so these application logs are not displayed in the invoking console.
See [DEPLOYMENT.md](DEPLOYMENT.md) for deployment instructions.

## Local setup and operation

The documented Windows environment uses Python 3.11, the Python launcher
(`py`), and Windows PowerShell 5.1 or PowerShell 7. Runtime dependencies are
pinned in `requirements.txt`; the development/test dependency set is pinned
in `requirements-dev.txt`.

From the repository root, create the runtime environment and install its
dependencies:

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

The Waitress scripts expect the virtual environment's
`.venv\Scripts\waitress-serve.exe`. Start the service with:

```powershell
.\scripts\start.ps1
```

The default bind address and port are `127.0.0.1:8000`. Configure them without
editing the script:

```powershell
.\scripts\start.ps1 -BindAddress 127.0.0.1 -Port 8081
```

Startup waits a bounded time for `/healthz`. The scripts reject duplicate
starts and unavailable ports, and write process metadata and logs under
`logs/`. Before stopping a process, they verify its recorded PID, start time,
executable, project root, and Waitress command line. Stale or invalid metadata
is reported rather than used to terminate an unverified process. The default
loopback address is intended for local access; a non-loopback bind can expose
the application to the network.

Check and stop the managed instance with:

```powershell
.\scripts\status.ps1
.\scripts\stop.ps1
```

### HTTP deployment smoke check

Run the smoke check only after the application is listening:

```powershell
.\.venv\Scripts\python.exe .\scripts\smoke_check.py --base-url http://127.0.0.1:8000
```

The command performs real HTTP requests: it requires `GET /healthz` to return
HTTP 200 with JSON `status: ok`, then submits a harmless addition to
`POST /calculate` and checks for the rendered result `Result: 5`. The base URL
is configurable; each request has a five-second default timeout, configurable
with `--timeout`. Success exits with code 0. Check failures exit nonzero and
write a diagnostic to stderr without printing submitted values or response
bodies.

## Tests and continuous integration

Install the development dependencies and run the Python suite with:

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest tests/ -v
```

The tests cover calculator dispatch and edge cases, Flask routes and expected
validation behavior, request privacy and exception tracebacks, and smoke-check
success/failure over HTTP. The smoke-check tests also execute the CLI in a
subprocess and check its exit codes. The PowerShell integration test covers
Waitress startup/readiness, duplicate starts, status and stop, a custom bind
address, health timeout cleanup, port conflicts, stale/invalid metadata, and
unrelated-process protection.

`.github/workflows/ci.yml` runs on pushes to `main` and `feature/*`, and on
pull requests targeting `main`. It defines:

- **Run Python Unit Tests:** Ubuntu with Python 3.11; installs
  `requirements-dev.txt` and runs `python -m pytest tests/ -v`.
- **Verify Windows Waitress scripts:** Windows with Python 3.11; installs the
  runtime requirements into `.venv` and runs
  `tests/test_waitress_scripts.ps1`.

CI confirms the configured checks for a particular commit. It does not run an
AI review.

## Deployment artifact

`.github/workflows/package.yml` runs on pushes to `main` and by
`workflow_dispatch`; it is not configured to run for pull requests. The
workflow validates required inputs, then builds and uploads
`calculator-${GITHUB_SHA}.zip`. The archive contains the Flask application,
calculator module, templates, runtime `requirements.txt`, and the `scripts/`
directory (including Waitress lifecycle scripts and `smoke_check.py`).
`DEPLOYMENT.md` is copied into the archive as its `README.md`. The ZIP does
not include development dependencies or the test suite.

## Historical calculator review and regression fixes

The original AI-assisted report reviewed an earlier version of
`app/calculator.py`. It identified integer division as a source of lost
fractional results and missing empty-average handling. These are historical
findings, not current defects:

1. Division now uses `/`, with regression coverage for positive and negative
   fractional results in `test_division_preserves_decimal_precision`.
2. `average([])` now raises `ValueError`, covered by
   `test_average_empty_list`.
3. Division by zero now raises a descriptive `ZeroDivisionError`, covered by
   `test_division_by_zero`.

The initial report also suggested broader type validation for direct calls to
`average`. That suggestion was not established as a required API change. The
web form routes validate user-entered finite numbers; the calculator module's
documented behavior should not be inferred to include validation beyond its
implemented checks.

The original report's risk rating, merge recommendation, checklist, and CI
status describe that review at the time. They are not current review or build
statuses. Consult the current pull request and Actions run for their present
state.

## AI review limitations

The AI-assisted review is manually initiated and may miss defects or suggest
changes that are not appropriate for the intended contract. A developer must
validate each finding, decide whether it is in scope, add suitable regression
coverage, and review the resulting changes. GitHub Actions provides automated
test and packaging checks, not automated AI code review.

For concise setup instructions, see [README.md](README.md). For extracted-ZIP
installation and operation, see [DEPLOYMENT.md](DEPLOYMENT.md).
