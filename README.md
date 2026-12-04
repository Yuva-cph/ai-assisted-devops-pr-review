# Calculator

A small Flask calculator with a Waitress WSGI server.

## Requirements

- Windows with Python 3.11 and the Python launcher (`py`)
- PowerShell

## Set up the environment

Run these commands from the repository root:

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

`requirements.txt` pins the runtime dependencies and their resolved
dependencies. To install the pinned development and test dependencies as well,
use:

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
```

## Run locally with Waitress

From the repository root, start the app bound to the local machine:

```powershell
.\.venv\Scripts\waitress-serve.exe --listen=127.0.0.1:8000 app.web:app
```

Open <http://127.0.0.1:8000/> in a browser. Stop the foreground server with
`Ctrl+C`.

In another PowerShell window, verify the health endpoint:

```powershell
(Invoke-RestMethod -Uri http://127.0.0.1:8000/healthz).status
```

The expected response is `ok`. The application also responds to requests at
`/calculate` and `/average` through the web forms.

Automated start/stop/status scripts and a reusable deployment smoke-test
command are tracked in [issue #10](https://github.com/Yuva-cph/ai-assisted-devops-pr-review/issues/10)
and [issue #11](https://github.com/Yuva-cph/ai-assisted-devops-pr-review/issues/11).
Until those are available, use the manual commands above; the health endpoint
is the current verification step.

## Run tests

Install the development lock if it is not already installed, then run:

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest tests/ -v
```
