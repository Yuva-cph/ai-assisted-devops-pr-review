# Calculator

A small Flask calculator with a Waitress WSGI server.

## Requirements

- Windows with Python 3.11 and the Python launcher (`py`)
- Windows PowerShell 5.1 or PowerShell 7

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

## Start and manage the application

From the repository root, run these commands in PowerShell:

```powershell
.\scripts\start.ps1
```

The start script waits for `/healthz` before reporting readiness. The default
address is `127.0.0.1:8000`; override it without editing the scripts:

```powershell
.\scripts\start.ps1 -BindAddress 127.0.0.1 -Port 8081
```

Open <http://127.0.0.1:8000/> in a browser when using the defaults. The status
script checks both the tracked process and its health endpoint. The stop script
only stops the verified Waitress process recorded for this checkout. Logs and
process metadata are written under the ignored `logs/` directory.
Only one managed Waitress instance is supported per checkout.

Check the process and health status while the server is running:

```powershell
.\scripts\status.ps1
```

To stop the managed instance:

```powershell
.\scripts\stop.ps1
```

The default loopback binding is safe for local use. Binding to a non-loopback
address can expose the app to other machines on the network.

If a script reports stale or invalid process metadata, it will not stop or
replace a process automatically. Verify the recorded PID is no longer this
application before removing `logs/waitress-instance.json`.

The app also responds to `/calculate` and `/average` through the web forms.

Automated request logging and a reusable deployment smoke-test command are
tracked in [issue #11](https://github.com/Yuva-cph/ai-assisted-devops-pr-review/issues/11).
Until those are available, use the health endpoint for verification:

```powershell
(Invoke-RestMethod -Uri http://127.0.0.1:8000/healthz).status
```

The expected response is `ok`.

## Run tests

Install the development lock if it is not already installed, then run:

```powershell
.\.venv\Scripts\python.exe -m pip install -r requirements-dev.txt
.\.venv\Scripts\python.exe -m pytest tests/ -v
```
