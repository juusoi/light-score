from typing import Any

import pytest
import requests.adapters

httpx: Any
try:
    import httpx as _httpx

    httpx = _httpx
except ImportError:  # pragma: no cover - optional when only frontend extras installed
    httpx = None


@pytest.fixture(autouse=True)
def isolate_frontend_unit_tests(monkeypatch: pytest.MonkeyPatch) -> None:
    """Fail fast if a frontend unit test attempts real outbound HTTP."""

    def _block_requests_send(
        self: requests.adapters.HTTPAdapter,
        request: requests.PreparedRequest,
        *args: Any,
        **kwargs: Any,
    ) -> requests.Response:
        pytest.fail(
            f"Unmocked outbound HTTP request in frontend unit test: "
            f"{request.method} {request.url}"
        )

    monkeypatch.setattr(requests.adapters.HTTPAdapter, "send", _block_requests_send)

    if httpx is not None:

        def _block_httpx_sync(self: Any, request: Any) -> Any:
            pytest.fail(
                f"Unmocked outbound HTTP request in frontend unit test: "
                f"{request.method} {request.url}"
            )

        monkeypatch.setattr(httpx.HTTPTransport, "handle_request", _block_httpx_sync)
