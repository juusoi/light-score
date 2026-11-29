import httpx
import pytest


@pytest.fixture(autouse=True)
def isolate_functions_unit_tests(monkeypatch: pytest.MonkeyPatch) -> None:
    """Fail fast if a functions unit test attempts real outbound HTTP."""

    def _block_sync_http(
        self: httpx.HTTPTransport, request: httpx.Request
    ) -> httpx.Response:
        pytest.fail(
            f"Unmocked outbound HTTP request in functions unit test: "
            f"{request.method} {request.url}"
        )

    async def _block_async_http(
        self: httpx.AsyncHTTPTransport, request: httpx.Request
    ) -> httpx.Response:
        pytest.fail(
            f"Unmocked outbound HTTP request in functions unit test: "
            f"{request.method} {request.url}"
        )

    monkeypatch.setattr(httpx.HTTPTransport, "handle_request", _block_sync_http)
    monkeypatch.setattr(
        httpx.AsyncHTTPTransport, "handle_async_request", _block_async_http
    )
