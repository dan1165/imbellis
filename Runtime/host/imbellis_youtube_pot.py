"""On-device PO token provider for YouTube, backed by BotGuard in JavaScriptCore.

yt-dlp asks registered PoTokenProviders for GVS/player tokens. The standard
bgutils-js flow is pure JavaScript plus two HTTPS calls to Google's WAA
endpoints. Imbellis runs the JavaScript bundle in the app's JavaScriptCore context
through `imbellis_youtube.eval_js` and the network calls through embedded Python, so
no external server or subprocess is needed.

Adapted from the GPLv3 Keraunos PO-token helper (which itself follows
Brainicism/bgutil-ytdlp-pot-provider and LuanRT/bgutils-js). Errors reject the
request so extraction gracefully degrades to a token-less attempt.
"""
from __future__ import annotations

import contextlib
import json
import os
import sys
import urllib.request

_REQUESTKEY = "O43z0dpjhgX20SCx4KAo"
_GOOG = "https://jnn-pa.googleapis.com/$rpc/google.internal.waa.v1.Waa"
_GOOG_API_KEY = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
_USER_AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36(KHTML, like Gecko)"

_BUNDLE_CACHE: str | None = None


def _bundle_js() -> str:
    global _BUNDLE_CACHE
    if _BUNDLE_CACHE is None:
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "bgutils.bundle.js")
        with open(path, "r", encoding="utf-8") as handle:
            _BUNDLE_CACHE = handle.read()
    return _BUNDLE_CACHE


def _eval_js(script: str, timeout_ms: float) -> str:
    import imbellis_youtube  # noqa: PLC0415

    return imbellis_youtube.eval_js(script, timeout_ms)


def _waa_post(endpoint: str, payload) -> list:
    data = json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(
        f"{_GOOG}/{endpoint}",
        data=data,
        headers={
            "content-type": "application/json+protobuf",
            "x-goog-api-key": _GOOG_API_KEY,
            "x-user-agent": "grpc-web-javascript/0.1",
            "user-agent": _USER_AGENT,
        },
    )
    with urllib.request.urlopen(request, timeout=10) as response:
        return json.loads(response.read().decode("utf-8"))


def _snapshot_snippet(raw_challenge) -> str:
    return _bundle_js() + ("""
(async () => {
  const ch = globalThis.BG.Challenge.parseChallengeData(%s);
  (0, eval)(ch.interpreterJavascript.privateDoNotAccessOrElseSafeScriptWrappedValue);
  const bg = await globalThis.BG.BotGuardClient.create(
      { program: ch.program, globalName: ch.globalName, globalObj: globalThis });
  const sig = [];
  const botguardResponse = await bg.snapshotSynchronous({ webPoSignalOutput: sig });
  globalThis.__imbellis_sig = sig;
  console.log(botguardResponse);
})().catch(e => console.log("__IMBELLIS_JS_ERROR__" + (e && e.stack || e)));
""" % json.dumps(raw_challenge))


def _mint_snippet(integrity_response, identifier) -> str:
    integrity_data = {
        "integrityToken": integrity_response[0],
        "estimatedTtlSecs": integrity_response[1] if len(integrity_response) > 1 else None,
        "mintRefreshThreshold": integrity_response[2] if len(integrity_response) > 2 else None,
        "websafeFallbackToken": integrity_response[3] if len(integrity_response) > 3 else None,
    }
    return _bundle_js() + ("""
(async () => {
  const minter = await globalThis.BG.WebPoMinter.create(%s, globalThis.__imbellis_sig);
  console.log(await minter.mintAsWebsafeString(%s));
})().catch(e => console.log("__IMBELLIS_JS_ERROR__" + (e && e.stack || e)));
""" % (json.dumps(integrity_data), json.dumps(identifier)))


def _full_botguard_token(identifier: str) -> str:
    raw = _waa_post("Create", [_REQUESTKEY])
    botguard_response = _eval_js(_snapshot_snippet(raw), 10000)
    if not botguard_response or botguard_response.startswith(("__IMBELLIS_JS_ERROR__", "__KERAUNOS_JS_ERROR__")):
        raise RuntimeError(f"BotGuard snapshot failed: {botguard_response!r}")
    integrity = _waa_post("GenerateIT", [_REQUESTKEY, botguard_response])
    token = _eval_js(_mint_snippet(integrity, identifier), 10000)
    if not token or token.startswith(("__IMBELLIS_JS_ERROR__", "__KERAUNOS_JS_ERROR__")):
        raise RuntimeError(f"BotGuard mint failed: {token!r}")
    return token.strip()


def _cold_start_snippet(identifier: str) -> str:
    return _bundle_js() + (
        "\nconsole.log(globalThis.BG.PoToken.generateColdStartToken(%s));" % json.dumps(identifier)
    )


def install(yt_dlp_module) -> None:
    pot_mod = sys.modules.get("yt_dlp.extractor.youtube.pot.provider")
    if pot_mod is None:
        import yt_dlp.extractor.youtube.pot.provider as pot_mod  # noqa: PLC0415
    if getattr(pot_mod, "_imbellis_pot_provider_installed", False):
        return

    import imbellis_youtube  # noqa: PLC0415

    PoTokenProvider = pot_mod.PoTokenProvider
    PoTokenProviderRejectedRequest = pot_mod.PoTokenProviderRejectedRequest
    PoTokenResponse = pot_mod.PoTokenResponse
    register_provider = pot_mod.register_provider

    class ImbellisPoTokenProviderPTP(PoTokenProvider):
        PROVIDER_VERSION = "1.0.0"
        BUG_REPORT_LOCATION = "https://github.com/Imbellis"
        _SUPPORTED_CLIENTS = ("web", "web_safari", "mweb", "tv", "web_embedded")

        def is_available(self) -> bool:
            return imbellis_youtube.js_available()

        def _real_request_pot(self, request):
            identifier = request.visitor_data or request.data_sync_id
            if not identifier:
                raise PoTokenProviderRejectedRequest(
                    "no visitor_data/data_sync_id to bind a PO token"
                )

            # Tier 2: full BotGuard attestation.
            with contextlib.suppress(Exception):
                token = _full_botguard_token(identifier)
                if token:
                    return PoTokenResponse(po_token=token)

            # Tier 1: synchronous cold-start token (no network). Helps when
            # YouTube's StreamProtectionStatus is 2; otherwise extraction simply
            # proceeds without a token.
            with contextlib.suppress(Exception):
                token = _eval_js(_cold_start_snippet(identifier), 5000)
                if token and not token.startswith(("__IMBELLIS_JS_ERROR__", "__KERAUNOS_JS_ERROR__")):
                    return PoTokenResponse(po_token=token.strip())

            raise PoTokenProviderRejectedRequest("PO token minting failed")

    register_provider(ImbellisPoTokenProviderPTP)
    pot_mod._imbellis_pot_provider_installed = True
    install.last_provider = ImbellisPoTokenProviderPTP  # type: ignore[attr-defined]


install.last_provider = None  # type: ignore[attr-defined]
