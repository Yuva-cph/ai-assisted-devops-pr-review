# Calculator deployment

These instructions apply to the extracted calculator ZIP. Run the commands
from the directory containing this file, `app`, and `requirements.txt`.

## Requirements

- Windows with Python 3.11 and the Python launcher (`py`)
- Windows PowerShell 5.1 or PowerShell 7

## Install runtime dependencies

Create a virtual environment and install the pinned runtime dependencies:

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

## Start and manage the application

Start the application from the extracted directory:

```powershell
.\scripts\start.ps1
```

The script waits for `/healthz` before reporting readiness. The default address
is `127.0.0.1:8000`. To change the bind address or port without editing scripts:

```powershell
.\scripts\start.ps1 -BindAddress 127.0.0.1 -Port 8081
```

Use the status command to check the tracked process and health endpoint:

```powershell
.\scripts\status.ps1
```

After starting the application, verify the running service over HTTP:

```powershell
.\.venv\Scripts\python.exe .\scripts\smoke_check.py --base-url http://127.0.0.1:8000
```

The smoke check validates `/healthz` and submits a harmless calculator request.
Pass a different `--base-url` to check another deployment. Failure diagnostics
identify the failing check without printing submitted values or response bodies.
The application emits timestamped request logs and unexpected-exception
tracebacks to stderr without logging submitted values. When launched with
`scripts/start.ps1`, stderr is captured in
`logs/waitress-<timestamp>.stderr.log`, not shown in the console.

Only one managed Waitress instance is supported per extracted directory.

Open <http://127.0.0.1:8000/> in a browser when using the defaults. Stop only
the verified instance started for this extracted directory:

```powershell
.\scripts\stop.ps1
```

Logs and process metadata are stored under the local `logs/` directory. If a
script reports stale or invalid metadata, it will not stop or replace a process
automatically. Verify the recorded PID is no longer this application before
removing `logs/waitress-instance.json`. The default loopback binding is for
local use; a non-loopback address can expose the app to the network.
