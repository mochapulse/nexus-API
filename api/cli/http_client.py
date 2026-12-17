"""HTTP client helpers for Nexus API and ESP32 requests.

Provides thin wrappers around :mod:`httpx` that handle base URLs,
authentication headers, and TLS verification in one place.
All connections are forced to IPv4 via ``local_address="0.0.0.0"``.

Functions
---------
nexus_get(path)
    GET against the Nexus API server.
nexus_post(path, json=None)
    POST against the Nexus API server, with an optional JSON body.
nexus_delete(path)
    DELETE against the Nexus API server.
esp_get(path)
    GET against the ESP32 device (HTTPS, verify=False).
esp_post(path)
    POST against the ESP32 device (HTTPS, verify=False).
"""

import httpx

import api.config.runtime as runtime

_NEXUS_BASE = f"http://{runtime.NEXUS_IP}:{runtime.NEXUS_PORT}/api/v1"
_ESP_BASE = f"https://{runtime.ESP_IP}:{runtime.ESP_PORT}"

_NEXUS_TIMEOUT = httpx.Timeout(5.0)
_ESP_TIMEOUT = httpx.Timeout(5.0)

_nexus_client = httpx.Client(
    transport=httpx.HTTPTransport(local_address="0.0.0.0"),
    timeout=_NEXUS_TIMEOUT,
)

_esp_client = httpx.Client(
    transport=httpx.HTTPTransport(local_address="0.0.0.0"),
    verify=False,
    timeout=_ESP_TIMEOUT,
)


def nexus_get(path: str, *, timeout: float | httpx.Timeout = _NEXUS_TIMEOUT) -> httpx.Response:
    """GET ``/api/v1/{path}`` on the Nexus API server.

    Parameters
    ----------
    path : str
        Endpoint path without the ``/api/v1`` prefix (e.g. ``"health"``).
    timeout : float or httpx.Timeout
        HTTP request timeout.

    Returns:
        :class:`httpx.Response` — caller should handle status codes.
    """
    return _nexus_client.get(
        f"{_NEXUS_BASE}/{path}",
        headers={"X-API-Key": runtime.API_KEY},
        timeout=timeout,
    )


def nexus_post(path: str, json: dict | None = None) -> httpx.Response:
    """POST ``/api/v1/{path}`` on the Nexus API server.

    Parameters
    ----------
    path : str
        Endpoint path without the ``/api/v1`` prefix
        (e.g. ``"power/poweroff"``).
    json : dict | None
        Optional JSON request body. Omitted (``None``) sends no body,
        matching the existing no-argument callers.

    Returns:
        :class:`httpx.Response` — caller should handle status codes.
    """
    return _nexus_client.post(
        f"{_NEXUS_BASE}/{path}",
        headers={"X-API-Key": runtime.API_KEY},
        json=json,
    )


def nexus_delete(path: str) -> httpx.Response:
    """DELETE ``/api/v1/{path}`` on the Nexus API server.

    Parameters
    ----------
    path : str
        Endpoint path without the ``/api/v1`` prefix
        (e.g. ``"mc-server/watchdog"``).

    Returns:
        :class:`httpx.Response` — caller should handle status codes.
    """
    return _nexus_client.delete(
        f"{_NEXUS_BASE}/{path}",
        headers={"X-API-Key": runtime.API_KEY},
    )


def esp_get(path: str) -> httpx.Response:
    """GET ``{path}`` on the ESP32 device (HTTPS, verify=False).

    Parameters
    ----------
    path : str
        Full path on the ESP (e.g. ``"api/status"``).

    Returns:
        :class:`httpx.Response` — caller should handle status codes.
    """
    return _esp_client.get(
        f"{_ESP_BASE}/{path}",
        headers={"X-API-Key": runtime.ESP_API_KEY},
    )


def esp_post(path: str) -> httpx.Response:
    """POST ``{path}`` on the ESP32 device (HTTPS, verify=False).

    Parameters
    ----------
    path : str
        Full path on the ESP (e.g. ``"api/wol"``).

    Returns:
        :class:`httpx.Response` — caller should handle status codes.
    """
    return _esp_client.post(
        f"{_ESP_BASE}/{path}",
        headers={"X-API-Key": runtime.ESP_API_KEY},
    )
