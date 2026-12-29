"""Tests for GitHub API rate-limit detection and user-facing error handling."""
from __future__ import annotations
import logging
from types import SimpleNamespace
from unittest.mock import MagicMock
import pytest
import requests
import motion_connector as mc
from motion_connector import (
    MOTIONConnector,
    _BootloaderInstallThread,
    _BootloaderSourceError,
    _ConsoleFirmwareDownloadThread,
    _ConsoleFpgaUpdateThread,
    _FpgaSourceError,
)
from utils.github_rate_limit import (
    check_github_rate_limit_exhausted,
    format_github_rate_limit_error,
    format_rate_limit_message,
)

@pytest.fixture(autouse=True)

def _stub_mc_logger(monkeypatch):
    monkeypatch.setattr(mc, "logger", logging.getLogger("motion_connector"))

def _http_error(status: int, headers: dict[str, str], text: str = "") -> requests.HTTPError:
    resp = SimpleNamespace(status_code=status, headers=headers, text=text)
    return requests.HTTPError(f"{status} Client Error: {text}", response=resp)

def test_403_and_429_rate_limit_formatting():
    err_403 = _http_error(
        403,
        {
            "X-RateLimit-Remaining": "0",
            "X-RateLimit-Reset": "1700001800",
            "Date": "Tue, 14 Nov 2023 22:13:20 GMT",
        },
        "API rate limit exceeded",
    )
    msg = format_github_rate_limit_error(err_403, now=1700000000.0, allow_api_fallback=False)
    assert msg is not None and "GitHub request limit reached, try again in ~30 minutes" in msg
    err_sec = _http_error(429, {"Retry-After": "90"}, "secondary rate limit")
    assert "~2 minutes" in (
        format_github_rate_limit_error(err_sec, now=1700000000.0, allow_api_fallback=False) or ""
    )
    err_date = _http_error(429, {"Retry-After": "Tue, 14 Nov 2023 22:18:20 GMT"}, "rate limit")
    assert "~5 minutes" in (
        format_github_rate_limit_error(err_date, now=1700000000.0, allow_api_fallback=False) or ""
    )
    assert format_rate_limit_message(None) == "GitHub request limit reached. Please try again later."

def test_rate_limit_fallback_and_non_rate_limit_errors(monkeypatch):
    fake_resp = MagicMock(
        status_code=200,
        headers={"Date": "Tue, 14 Nov 2023 22:13:20 GMT"},
        json=lambda: {"resources": {"core": {"remaining": 0, "reset": 1700000720}}},
    )
    monkeypatch.setattr(requests, "get", MagicMock(return_value=fake_resp))
    msg = format_github_rate_limit_error(_http_error(403, {}, "API rate limit exceeded"), now=1700000000.0)
    assert msg is not None and "~12 minutes" in msg
    assert "~12 minutes" in (check_github_rate_limit_exhausted() or "")
    ok_resp = MagicMock(status_code=200, headers={}, json=lambda: {"resources": {"core": {"remaining": 45}}})
    monkeypatch.setattr(requests, "get", MagicMock(return_value=ok_resp))
    assert check_github_rate_limit_exhausted() is None
    assert format_github_rate_limit_error(_http_error(404, {}, "Not Found"), allow_api_fallback=False) is None
    assert format_github_rate_limit_error(
        _http_error(403, {"X-RateLimit-Remaining": "42"}, "Resource not accessible"),
        allow_api_fallback=False,
    ) is None
    assert format_github_rate_limit_error(RuntimeError("boom"), allow_api_fallback=False) is None

def test_download_threads_stop_immediately_on_rate_limit(monkeypatch, tmp_path):
    err = _http_error(
        403,
        {
            "X-RateLimit-Remaining": "0",
            "X-RateLimit-Reset": "1700000600",
            "Date": "Tue, 14 Nov 2023 22:13:20 GMT",
        },
        "API rate limit exceeded",
    )
    fake_gh = MagicMock()
    fake_gh.get_release_by_tag.side_effect = err
    monkeypatch.setattr(mc, "GitHubReleases", MagicMock(return_value=fake_gh))
    monkeypatch.setattr(mc, "_downloads_dir", lambda: tmp_path)
    monkeypatch.setattr(mc, "production_asset", lambda kind: "prod.bin")
    fw = _ConsoleFirmwareDownloadThread.__new__(_ConsoleFirmwareDownloadThread)
    fw._connector = SimpleNamespace(_github_disabled=False, _fw_temp_files={})
    fw._target, fw._tag, fw._filename = "console", "1.8.3", ""
    fw.progress, fw.ready, fw.failed = MagicMock(), MagicMock(), MagicMock()
    fw.run()
    assert fake_gh.get_release_by_tag.call_count == 1
    assert "GitHub request limit reached" in fw.failed.emit.call_args[0][0]
    fake_gh.get_release_by_tag.reset_mock()
    bl = _BootloaderInstallThread.__new__(_BootloaderInstallThread)
    bl._connector = SimpleNamespace(_github_disabled=False)
    bl._target, bl._tag, bl._local_path, bl.progress = "console", "1.8.3", "", MagicMock()
    with pytest.raises(_BootloaderSourceError, match="GitHub request limit reached"):
        bl._resolve_image("console")
    assert fake_gh.get_release_by_tag.call_count == 1
    fake_gh.get_release_by_tag.reset_mock()
    fpga = _ConsoleFpgaUpdateThread.__new__(_ConsoleFpgaUpdateThread)
    fpga._connector = SimpleNamespace(_github_disabled=False)
    fpga._target, fpga._tag, fpga.progress = "TA", "2.1.0", MagicMock()
    with pytest.raises(_FpgaSourceError, match="GitHub request limit reached"):
        fpga._download_jed_from_github()
    assert fake_gh.get_release_by_tag.call_count == 1

def test_version_queries_emit_rate_limit_signal_and_log_warning(monkeypatch, caplog):
    err = _http_error(
        403,
        {
            "X-RateLimit-Remaining": "0",
            "X-RateLimit-Reset": "1700000900",
            "Date": "Tue, 14 Nov 2023 22:13:20 GMT",
        },
        "API rate limit exceeded",
    )
    fake_gh = MagicMock()
    fake_gh.get_latest_release.side_effect = err
    monkeypatch.setattr(mc, "GitHubReleases", MagicMock(return_value=fake_gh))
    connector = MOTIONConnector.__new__(MOTIONConnector)
    connector._github_disabled = False
    connector._console_mutex = MagicMock()
    connector.latestFpgaVersionInfoReceived = MagicMock()
    connector.latestVersionInfoReceived = MagicMock()
    connector.githubRateLimitExceeded = MagicMock()
    with caplog.at_level("WARNING"):
        connector.queryConsoleLatestFpgaVersionInfo()
    assert "GitHub request limit reached" in connector.githubRateLimitExceeded.emit.call_args[0][0]
    assert "queryConsoleLatestFpgaVersionInfo" in caplog.text
    fake_console = MagicMock()
    fake_console.get_latest_version_info.return_value = {
        "latest": {"tag_name": None, "published_at": None},
        "releases": {},
    }
    monkeypatch.setattr(mc.motion_interface, "console", fake_console)
    monkeypatch.setattr(
        mc,
        "check_github_rate_limit_exhausted",
        lambda: "GitHub request limit reached, try again in ~9 minutes (resets at 12:34).",
    )
    connector.githubRateLimitExceeded.reset_mock()
    caplog.clear()
    with caplog.at_level("WARNING"):
        connector.queryConsoleLatestVersionInfo()
    assert "~9 minutes" in connector.githubRateLimitExceeded.emit.call_args[0][0]
    assert "queryConsoleLatestVersionInfo" in caplog.text
