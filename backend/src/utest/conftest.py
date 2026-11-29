from collections.abc import Generator

import httpx
import pytest

from .. import main as backend_main  # ty: ignore[import-not-found]


def _clear_backend_caches() -> None:
    backend_main._games_cache.clear()
    backend_main._live_standings_cache.clear()
    backend_main._teams_cache_ts = None
    backend_main._teams_cache_data = None
    backend_main._bracket_cache = None


@pytest.fixture(autouse=True)
def isolate_backend_unit_tests(
    monkeypatch: pytest.MonkeyPatch,
) -> Generator[None, None, None]:
    """Ensure backend unit tests are offline, cache-isolated, and env-independent.

    Uses ``pytest.fail`` (a ``BaseException`` subclass) so broad ``except Exception:``
    fallback blocks inside route handlers cannot swallow unmocked HTTP calls.
    """

    def _block_sync_http(
        self: httpx.HTTPTransport, request: httpx.Request
    ) -> httpx.Response:
        pytest.fail(
            f"Unmocked outbound HTTP request in backend unit test: "
            f"{request.method} {request.url}"
        )

    async def _block_async_http(
        self: httpx.AsyncHTTPTransport, request: httpx.Request
    ) -> httpx.Response:
        pytest.fail(
            f"Unmocked outbound HTTP request in backend unit test: "
            f"{request.method} {request.url}"
        )

    monkeypatch.setattr(httpx.HTTPTransport, "handle_request", _block_sync_http)
    monkeypatch.setattr(
        httpx.AsyncHTTPTransport, "handle_async_request", _block_async_http
    )
    monkeypatch.setattr(backend_main, "MOCK_ESPN", False)
    _clear_backend_caches()
    yield
    _clear_backend_caches()
