"""Detect GitHub API rate-limit errors and format user-facing messages."""

from __future__ import annotations

from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
import math
import time
from typing import Any

import requests

_RATE_LIMIT_URL = "https://api.github.com/rate_limit"
_RATE_LIMIT_HINTS = ("rate limit", "secondary rate limit", "abuse detection")


def _get_header(headers: Any, name: str) -> str | None:
    if not headers:
        return None
    val = headers.get(name)
    if val is not None:
        return str(val).strip()
    lower = name.lower()
    for k, v in headers.items():
        if str(k).lower() == lower:
            return str(v).strip()
    return None


def _parse_int(value: str | None) -> int | None:
    try:
        return int(value) if value is not None else None
    except (TypeError, ValueError):
        return None


def _parse_http_date(value: str | None) -> float | None:
    if not value:
        return None
    try:
        dt = parsedate_to_datetime(value)
    except (TypeError, ValueError):
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.timestamp()


def _extract_response(exc: BaseException | None) -> Any | None:
    cur, seen = exc, set()
    while cur is not None and id(cur) not in seen:
        seen.add(id(cur))
        resp = getattr(cur, "response", None)
        if resp is not None:
            return resp
        cur = getattr(cur, "__cause__", None) or getattr(cur, "__context__", None)
    return None


def _query_rate_limit_endpoint(timeout: float = 5.0) -> tuple[int | None, float | None]:
    """Query the free GET /rate_limit endpoint (does not consume core quota)."""
    try:
        resp = requests.get(
            _RATE_LIMIT_URL,
            headers={"Accept": "application/vnd.github+json"},
            timeout=timeout,
        )
        if resp.status_code != 200:
            return None, None
        core = (resp.json().get("resources") or {}).get("core") or {}
        remaining = _parse_int(str(core["remaining"]) if core.get("remaining") is not None else None)
        reset_epoch = _parse_int(str(core["reset"]) if core.get("reset") is not None else None)
        server_now = _parse_http_date(_get_header(resp.headers, "Date"))
        now = server_now if server_now is not None else time.time()
        return remaining, (max(0.0, reset_epoch - now) if reset_epoch is not None else None)
    except Exception:
        return None, None


def format_rate_limit_message(wait_seconds: float | None = None, *, now: float | None = None) -> str:
    """Format a plain-language rate-limit message with an approximate wait time."""
    if wait_seconds is None or wait_seconds <= 0:
        return "GitHub request limit reached. Please try again later."
    base_now = time.time() if now is None else now
    reset_clock = datetime.fromtimestamp(base_now + wait_seconds).astimezone().strftime("%H:%M")
    minutes = max(1, int(math.ceil(wait_seconds / 60.0)))
    unit = "minute" if minutes == 1 else "minutes"
    return f"GitHub request limit reached, try again in ~{minutes} {unit} (resets at {reset_clock})."


def format_github_rate_limit_error(
    exc: BaseException,
    *,
    now: float | None = None,
    allow_api_fallback: bool = True,
) -> str | None:
    """Return a user-facing message if *exc* is a GitHub rate-limit error, else None."""
    resp = _extract_response(exc)
    if resp is None or getattr(resp, "status_code", None) not in (403, 429):
        return None
    headers = getattr(resp, "headers", None) or {}
    remaining = _parse_int(_get_header(headers, "X-RateLimit-Remaining"))
    reset_epoch = _parse_int(_get_header(headers, "X-RateLimit-Reset"))
    retry_after_raw = _get_header(headers, "Retry-After")
    server_now = _parse_http_date(_get_header(headers, "Date"))
    body_hint = any(
        text and any(h in str(text).lower() for h in _RATE_LIMIT_HINTS)
        for text in (getattr(resp, "text", None), str(exc))
    )
    if not (resp.status_code == 429 or remaining == 0 or retry_after_raw is not None or body_hint):
        return None

    effective_now = now if now is not None else (server_now if server_now is not None else time.time())
    wait_seconds: float | None = None
    if retry_after_raw is not None:
        retry_int = _parse_int(retry_after_raw)
        if retry_int is not None:
            wait_seconds = max(0.0, float(retry_int))
        else:
            retry_epoch = _parse_http_date(retry_after_raw)
            if retry_epoch is not None:
                wait_seconds = max(0.0, retry_epoch - effective_now)
    elif reset_epoch is not None:
        wait_seconds = max(0.0, float(reset_epoch) - (server_now if server_now is not None else effective_now))
    elif allow_api_fallback:
        _, wait_seconds = _query_rate_limit_endpoint()
    return format_rate_limit_message(wait_seconds, now=now)


def check_github_rate_limit_exhausted(timeout: float = 5.0) -> str | None:
    """Check GitHub core rate limit via the free /rate_limit endpoint."""
    remaining, wait_seconds = _query_rate_limit_endpoint(timeout=timeout)
    return format_rate_limit_message(wait_seconds) if remaining == 0 else None
