#!/usr/bin/env python3
"""Verify the health and calculator endpoints of a running deployment."""

import argparse
from html.parser import HTMLParser
import json
import math
import sys
from http.client import HTTPException as HTTPClientException
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen


_MAX_RESPONSE_BYTES = 1024 * 1024


class SmokeCheckError(Exception):
    pass


class _ResultParser(HTMLParser):
    def __init__(self):
        super().__init__()
        self._inside_result = False
        self._result_parts = []

    def handle_starttag(self, tag, attrs):
        if tag == "p" and dict(attrs).get("id") == "result":
            self._inside_result = True

    def handle_endtag(self, tag):
        if tag == "p" and self._inside_result:
            self._inside_result = False

    def handle_data(self, data):
        if self._inside_result:
            self._result_parts.append(data)

    @property
    def result(self):
        return " ".join("".join(self._result_parts).split())


def _positive_timeout(value):
    try:
        timeout = float(value)
    except ValueError:
        raise argparse.ArgumentTypeError("timeout must be a positive number") from None
    if not math.isfinite(timeout) or timeout <= 0:
        raise argparse.ArgumentTypeError("timeout must be a positive number")
    return timeout


def _normalize_base_url(base_url):
    try:
        parsed = urlsplit(base_url)
        port = parsed.port
    except ValueError:
        raise SmokeCheckError("base URL is invalid") from None

    if (
        parsed.scheme not in {"http", "https"}
        or not parsed.hostname
        or parsed.username is not None
        or parsed.password is not None
        or parsed.query
        or parsed.fragment
    ):
        raise SmokeCheckError(
            "base URL must be an HTTP(S) URL without credentials, query, or fragment"
        )
    if port is not None and not 1 <= port <= 65535:
        raise SmokeCheckError("base URL contains an invalid port")

    return base_url.rstrip("/")


def _read_response(request, endpoint, timeout):
    try:
        with urlopen(request, timeout=timeout) as response:
            status = response.getcode()
            body = response.read(_MAX_RESPONSE_BYTES + 1)
    except HTTPError as error:
        error.close()
        raise SmokeCheckError(f"{endpoint} returned HTTP {error.code}") from None
    except (URLError, TimeoutError, OSError, ValueError, HTTPClientException) as error:
        raise SmokeCheckError(
            f"{endpoint} request failed ({type(error).__name__})"
        ) from None

    if len(body) > _MAX_RESPONSE_BYTES:
        raise SmokeCheckError(f"{endpoint} returned an unexpectedly large response")
    return status, body


def _check_health(base_url, timeout):
    endpoint = "GET /healthz"
    request = Request(f"{base_url}/healthz", headers={"Accept": "application/json"})
    status, body = _read_response(request, endpoint, timeout)
    if status != 200:
        raise SmokeCheckError(f"{endpoint} returned HTTP {status}")

    try:
        payload = json.loads(body.decode("utf-8"))
    except (ValueError, RecursionError):
        raise SmokeCheckError(f"{endpoint} returned an invalid JSON response") from None
    if not isinstance(payload, dict) or payload.get("status") != "ok":
        raise SmokeCheckError(f"{endpoint} did not report status=ok")


def _check_calculator(base_url, timeout):
    endpoint = "POST /calculate"
    payload = urlencode({"operation": "add", "a": "2", "b": "3"}).encode("ascii")
    request = Request(
        f"{base_url}/calculate",
        data=payload,
        headers={
            "Accept": "text/html",
            "Content-Type": "application/x-www-form-urlencoded",
        },
        method="POST",
    )
    status, body = _read_response(request, endpoint, timeout)
    if status != 200:
        raise SmokeCheckError(f"{endpoint} returned HTTP {status}")

    try:
        document = body.decode("utf-8")
    except UnicodeDecodeError:
        raise SmokeCheckError(f"{endpoint} returned an invalid text response") from None
    result = _ResultParser()
    result.feed(document)
    if result.result != "Result: 5":
        raise SmokeCheckError(f"{endpoint} did not return the expected calculation result")


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="Check the health and calculator endpoints of a running deployment."
    )
    parser.add_argument(
        "--base-url",
        default="http://127.0.0.1:8000",
        help="application base URL (default: http://127.0.0.1:8000)",
    )
    parser.add_argument(
        "--timeout",
        type=_positive_timeout,
        default=5.0,
        help="per-request timeout in seconds (default: 5)",
    )
    arguments = parser.parse_args(argv)

    try:
        base_url = _normalize_base_url(arguments.base_url)
        _check_health(base_url, arguments.timeout)
        _check_calculator(base_url, arguments.timeout)
    except SmokeCheckError as error:
        print(f"Smoke check failed: {error}.", file=sys.stderr)
        return 1

    print("Smoke check passed: health and calculator endpoints responded successfully.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
