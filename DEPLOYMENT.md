# Calculator deployment

These instructions apply to the extracted calculator ZIP. Run the commands
from the directory containing this file, `app`, and `requirements.txt`.

## Requirements

- Windows with Python 3.11 and the Python launcher (`py`)
- PowerShell

## Install runtime dependencies

Create a virtual environment and install the pinned runtime dependencies:

```powershell
py -3.11 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
```

## Start the application

Start Waitress bound to the local machine:

```powershell
.\.venv\Scripts\waitress-serve.exe --listen=127.0.0.1:8000 app.web:app
```

Open <http://127.0.0.1:8000/> in a browser. Stop the foreground server with
`Ctrl+C`.

To check that the application is responding, open another PowerShell window
and run:

```powershell
(Invoke-RestMethod -Uri http://127.0.0.1:8000/healthz).status
```

The expected response is `ok`.
