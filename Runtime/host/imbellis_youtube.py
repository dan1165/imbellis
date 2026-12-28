"""In-process YouTube helpers for Imbellis.

yt-dlp 2025.11+ solves YouTube's n/sig challenges through the EJS provider
framework, whose built-in providers shell out to deno/node/bun/quickjs. iOS
cannot spawn those binaries, so this module registers a provider that runs the
same solver bundle (yt_dlp_ejs, shipped inside the official yt-dlp zipapp) in
the app's in-process JavaScriptCore context via `_imbellisbridge.eval_js`.

The BotGuard / PO-token provider is installed separately by
`imbellis_youtube_pot.py` when its bundle is available.
"""
from __future__ import annotations

import json
import os
import sys
import tempfile

try:
    import _imbellisbridge as _bridge  # type: ignore
except Exception:  # Linux tests
    _bridge = None

_js_backend = None
_js_backend_label = "JavaScriptCore"


def set_js_backend(fn, label: str = "JavaScriptCore") -> None:
    """Test seam used on Linux (for example a Node.js-backed evaluator)."""
    global _js_backend, _js_backend_label
    _js_backend = fn
    if label:
        _js_backend_label = label


def js_available() -> bool:
    if _js_backend is not None:
        return True
    return _bridge is not None and hasattr(_bridge, "eval_js")


def eval_js(script: str, timeout_ms: float = 10000) -> str:
    if _js_backend is not None:
        return _js_backend(script, timeout_ms)
    if _bridge is not None and hasattr(_bridge, "eval_js"):
        return _bridge.eval_js(script, float(timeout_ms))
    raise RuntimeError("No in-process JavaScript runtime is available")


def _looks_like_js_error(value: str) -> bool:
    return value.startswith(("__IMBELLIS_JS_ERROR__", "__KERAUNOS_JS_ERROR__"))


def install(yt_dlp_module) -> None:
    """Register the JavaScriptCore EJS provider on the currently loaded yt_dlp."""
    ejs_mod = sys.modules.get("yt_dlp.extractor.youtube.jsc._builtin.ejs")
    if ejs_mod is None:
        import yt_dlp.extractor.youtube.jsc._builtin.ejs as ejs_mod  # noqa: PLC0415
    if getattr(ejs_mod, "_imbellis_jsc_provider_installed", False):
        return

    from yt_dlp.extractor.youtube.jsc.provider import (  # noqa: PLC0415
        JsChallengeProviderError,
        register_preference,
        register_provider,
    )

    EJSBaseJCP = ejs_mod.EJSBaseJCP
    provider_label = _js_backend_label

    class ImbellisJavaScriptCoreJCP(EJSBaseJCP):
        PROVIDER_NAME = "javascriptcore"
        PROVIDER_VERSION = "1.0.0"
        BUG_REPORT_LOCATION = "https://github.com/Imbellis"
        JS_RUNTIME_NAME = provider_label

        def is_available(self, /) -> bool:
            # In-process JSC is not one of yt-dlp's external-binary runtimes, so
            # the base class's runtime_info check would always reject it.
            return js_available() and self._available

        def _run_js_runtime(self, stdin: str, /) -> str:
            try:
                out = eval_js(stdin, 15000)
            except Exception as exc:  # bridge missing / JSC failure
                raise JsChallengeProviderError(f"JavaScriptCore evaluation failed: {exc}") from exc
            out = (out or "").strip()
            if _looks_like_js_error(out):
                raise JsChallengeProviderError(out)
            return out

    register_provider(ImbellisJavaScriptCoreJCP)

    def _prefer_jsc(provider, requests) -> int:
        return 1000 if provider is ImbellisJavaScriptCoreJCP else 0

    register_preference(ImbellisJavaScriptCoreJCP)(_prefer_jsc)
    ejs_mod._imbellis_jsc_provider_installed = True

    # Expose the class for tests/diagnostics without importing it elsewhere.
    install.last_provider = ImbellisJavaScriptCoreJCP  # type: ignore[attr-defined]


install.last_provider = None  # type: ignore[attr-defined]


def node_test_backend(script: str, timeout_ms: float = 10000) -> str:
    """Linux-only test seam: evaluate a script with Node.js as a stand-in for JSC."""
    import subprocess  # noqa: PLC0415

    with tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8") as handle:
        handle.write(script)
        path = handle.name
    try:
        proc = subprocess.run(
            ["node", path], capture_output=True, text=True, timeout=max(1.0, timeout_ms / 1000.0)
        )
        if proc.returncode != 0:
            return "__IMBELLIS_JS_ERROR__" + (proc.stderr or "node failed")[-800:]
        return proc.stdout
    except Exception as exc:
        return "__IMBELLIS_JS_ERROR__" + str(exc)
    finally:
        try:
            os.unlink(path)
        except OSError:
            pass
