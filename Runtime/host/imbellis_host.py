"""In-process yt-dlp host for Imbellis.

This module runs inside the embedded CPython interpreter (Runtime/) on iOS and
inside a normal CPython during development.  It never spawns a subprocess:
yt-dlp is imported straight from the official `yt-dlp` zipapp, which is either
the bundled copy or an updated copy downloaded by the Swift updater.

The Swift side calls `handle(request_json)`.  Every response/progress/log message
is a JSON object emitted through `_imbellisbridge.emit` on iOS (or a Python callback
in tests).
"""
from __future__ import annotations

import contextlib
import importlib
import io
import json
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time
import traceback
import zipfile
from urllib.parse import urlsplit

try:  # built-in module registered by the C shim on iOS
    import _imbellisbridge as _bridge  # type: ignore
except Exception:  # pragma: no cover - Linux test path
    _bridge = None

_emitter = None
_cancel_checker = None
_ffmpeg_backend = None
_loaded_archive_stamp = None
_ffmpeg_version_cache = None
_jsc_ready_for = None
_load_lock = threading.RLock()
_stdio_lock = threading.Lock()
_active_runs: dict[int, "DownloadRun"] = {}
_active_runs_lock = threading.Lock()
_ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
_REDACT_RE = re.compile(r"(https?://)[^/@\s]+:[^/@\s]+@")
_VIDEO_CODEC_PREFIXES = ("avc1", "av01", "hvc1", "hev1", "vp09", "vp9")
_AUDIO_EXTS = {"m4a", "mp3", "aac", "flac", "wav", "ogg", "opus", "weba"}
_VIDEO_EXTS = {"mp4", "m4v", "mov", "mkv", "webm", "ts", "3gp"}
# Files written *around* the media (subtitles, thumbnails, metadata) are not
# download outputs: yt-dlp's subtitle downloader calls progress hooks for them,
# and they must not be reported as main files. They are picked up later as
# sidecars by _build_groups().
_SIDECAR_EXTS = {
    "vtt", "srt", "ass", "lrc", "ssa", "ttml", "json3", "srv1", "srv2", "srv3",
    "xml", "jpg", "jpeg", "png", "webp", "gif", "bmp", "avif",
}


def _is_sidecar_filename(filename: str) -> bool:
    lower = os.path.basename(filename).lower()
    if lower.endswith((".info.json", ".description")):
        return True
    ext = os.path.splitext(lower)[1].lstrip(".")
    return ext in _SIDECAR_EXTS


# ---------------------------------------------------------------------------
# Event plumbing
# ---------------------------------------------------------------------------

def set_emitter(fn):
    """Used by Linux tests to receive emitted JSON strings."""
    global _emitter
    _emitter = fn


def set_cancel_checker(fn):
    """Used by Linux tests to simulate task cancellation."""
    global _cancel_checker
    _cancel_checker = fn


def set_ffmpeg_backend(fn):
    """Linux test seam replacing in-process _imbellisbridge.ffmpeg(args).

    `fn(args) -> (returncode, stdout, stderr)`. On iOS the C bridge is used.
    """
    global _ffmpeg_backend, _ffmpeg_version_cache
    _ffmpeg_backend = fn
    _ffmpeg_version_cache = None


def set_js_backend(fn, label: str = "JavaScriptCore") -> None:
    """Linux test seam replacing in-process _imbellisbridge.eval_js(script, timeout)."""
    import imbellis_youtube  # noqa: PLC0415

    imbellis_youtube.set_js_backend(fn, label)


def ffmpeg_bridge_available() -> bool:
    if _bridge is not None and hasattr(_bridge, "ffmpeg"):
        return True
    return _ffmpeg_backend is not None


def _run_ffmpeg_backend(args: list[str]) -> tuple[int, str, str]:
    if _bridge is not None and hasattr(_bridge, "ffmpeg"):
        rc, out, err = _bridge.ffmpeg(args)
        return int(rc), str(out), str(err)
    if _ffmpeg_backend is not None:
        rc, out, err = _ffmpeg_backend(args)
        return int(rc), str(out), str(err)
    raise OSError("ffmpeg is not available in this build")


def cancel_mode() -> int:
    """0 = run normally, 1 = cancel and discard partials, 2 = pause and keep partials."""
    if _bridge is not None:
        try:
            if hasattr(_bridge, "request_mode"):
                return int(_bridge.request_mode())
            return 1 if _bridge.should_cancel() else 0
        except Exception:
            return 0
    if _cancel_checker is not None:
        try:
            value = _cancel_checker()
            if isinstance(value, bool):
                return 1 if value else 0
            return int(value or 0)
        except Exception:
            return 0
    return 0


def should_cancel() -> bool:
    return cancel_mode() != 0


def emit(payload: dict) -> None:
    try:
        text = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
    except Exception:
        text = json.dumps({"type": "error", "message": "internal serialization error"})
    if _bridge is not None:
        try:
            _bridge.emit(text)
        except Exception:
            pass
    elif _emitter is not None:
        _emitter(text)
    else:
        print(text, file=sys.stderr)


def clean_text(value) -> str:
    if value is None:
        return ""
    text = _ANSI_RE.sub("", str(value))
    text = _REDACT_RE.sub(r"\1***:***@", text)
    return text.strip()


# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------

class HostLogger:
    """Routes yt-dlp output to `log` events without flooding the UI."""

    def __init__(self, task_id: str | None, debug: bool = False):
        self.task_id = task_id
        self.debug_enabled = bool(debug)
        self.errors: list[str] = []
        self._last_download_line = 0.0

    def _send(self, level: str, msg) -> None:
        text = clean_text(msg)
        if not text:
            return
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        for line in lines[:12]:
            emit({"type": "log", "taskId": self.task_id, "level": level, "message": line[:1200]})

    def debug(self, msg) -> None:
        text = clean_text(msg)
        if not text:
            return
        if text.startswith("[debug] "):
            if self.debug_enabled:
                self._send("debug", text[len("[debug] "):])
            return
        # yt-dlp prints ordinary info and download progress through debug().
        if "[download]" in text and ("%" in text or "ETA" in text):
            if not self.debug_enabled:
                return
            now = time.monotonic()
            if now - self._last_download_line < 1.0:
                return
            self._last_download_line = now
        self._send("info", text)

    def info(self, msg) -> None:
        self._send("info", msg)

    def warning(self, msg) -> None:
        text = clean_text(msg)
        if "UNPLAYABLE formats" in text or "No supported JavaScript runtime" in text:
            if not self.debug_enabled:
                return
        self._send("warning", text)

    def error(self, msg) -> None:
        text = clean_text(msg)
        if text:
            self.errors.append(text)
        self._send("error", msg)


# ---------------------------------------------------------------------------
# yt-dlp loading and options
# ---------------------------------------------------------------------------

def _insert_archive(archive_path: str) -> None:
    if not archive_path:
        return
    path = os.path.abspath(os.path.expanduser(archive_path))
    if os.path.isfile(path) or os.path.isdir(path):
        if path in sys.path:
            sys.path.remove(path)
        sys.path.insert(0, path)


def _archive_stamp(archive_path: str):
    if not archive_path:
        return None
    path = os.path.abspath(os.path.expanduser(archive_path))
    try:
        st = os.stat(path)
    except OSError:
        return None
    return (path, st.st_mtime_ns, st.st_size)


def _purge_ytdlp_modules(previous_path: str | None) -> None:
    """Unload every yt_dlp/yt_dlp_ejs module so a new archive can be imported.

    The updater replaces the archive at the same path (or switches between the
    bundled and updated paths). Python caches both imported modules and
    zipimport's archive directory listing; both must be cleared.
    """
    for name in list(sys.modules):
        if (
            name == "yt_dlp"
            or name.startswith("yt_dlp.")
            or name == "yt_dlp_ejs"
            or name.startswith("yt_dlp_ejs.")
        ):
            sys.modules.pop(name, None)
    if previous_path:
        while previous_path in sys.path:
            sys.path.remove(previous_path)
    with contextlib.suppress(Exception):
        import zipimport  # noqa: PLC0415
        cache = getattr(zipimport, "_zip_directory_cache", None)
        if isinstance(cache, dict):
            for key in list(cache):
                if key == previous_path:
                    cache.pop(key, None)
    importlib.invalidate_caches()


def _install_ffmpeg_shim(yt_dlp) -> None:
    """Route yt-dlp's ffmpeg/ffprobe subprocess calls to the in-process library."""
    ffmod = sys.modules.get("yt_dlp.postprocessor.ffmpeg")
    if ffmod is None:
        ffmod = importlib.import_module("yt_dlp.postprocessor.ffmpeg")
    if getattr(ffmod, "_imbellis_ffmpeg_shim", False):
        return

    RealPopen = ffmod.Popen

    class ImbellisInProcessPopen:
        @classmethod
        def run(cls, cmd, timeout=None, input=None, **kwargs):
            prog = os.path.basename(os.fspath(cmd[0])) if cmd else ""
            is_ffmpeg = prog == "ffmpeg" or prog == "ffprobe"
            if is_ffmpeg and ffmpeg_bridge_available():
                args = [os.fspath(a) for a in cmd]
                rc, out, err = _run_ffmpeg_backend(args)
                # The embedded FFmpeg wrapper injects -hide_banner, which removes
                # the version banner from `ffmpeg -bsfs`. yt-dlp uses that call to
                # detect FFmpeg's version and feature flags, so prepend -version.
                if prog == "ffmpeg" and len(args) == 2 and args[1] == "-bsfs":
                    try:
                        vrc, vout, _ = _run_ffmpeg_backend([args[0], "-version"])
                        if vout:
                            out = vout.rstrip() + "\n" + (out or "")
                            rc = rc or vrc
                    except Exception:
                        pass
                if kwargs.get("stderr") is subprocess.STDOUT:
                    out = (out or "") + (err or "")
                    err = ""
                text_mode = bool(
                    kwargs.get("text") or kwargs.get("universal_newlines")
                    or kwargs.get("encoding") is not None
                )
                if not text_mode:
                    out = (out or "").encode("utf-8", "replace")
                    err = (err or "").encode("utf-8", "replace")
                return out, err, int(rc)
            return RealPopen.run(cmd, timeout=timeout, input=input, **kwargs)

    ffmod.Popen = ImbellisInProcessPopen
    utils_mod = sys.modules.get("yt_dlp.utils._utils")
    if utils_mod is not None:
        # _get_exe_version_output() lives in this module and calls Popen.run.
        utils_mod.Popen = ImbellisInProcessPopen
    # EmbedThumbnailPP imports Popen directly into its own module.
    with contextlib.suppress(Exception):
        embedmod = importlib.import_module("yt_dlp.postprocessor.embedthumbnail")
        if hasattr(embedmod, "Popen"):
            embedmod.Popen = ImbellisInProcessPopen
    ffmod._imbellis_ffmpeg_shim = True


def _install_youtube_helpers(yt_dlp) -> None:
    with contextlib.suppress(Exception):
        import imbellis_youtube  # noqa: PLC0415
        imbellis_youtube.install(yt_dlp)
    with contextlib.suppress(Exception):
        import imbellis_youtube_pot  # noqa: PLC0415
        imbellis_youtube_pot.install(yt_dlp)


def load_ytdlp(archive_path: str):
    with _load_lock:
        return _load_ytdlp_locked(archive_path)


def _load_ytdlp_locked(archive_path: str):
    global _loaded_archive_stamp, _ffmpeg_version_cache
    key = os.path.abspath(os.path.expanduser(archive_path)) if archive_path else ""
    stamp = _archive_stamp(key) if key else None
    if stamp is not None:
        if (
            "yt_dlp" in sys.modules
            and _loaded_archive_stamp is not None
            and stamp != _loaded_archive_stamp
        ):
            _purge_ytdlp_modules(_loaded_archive_stamp[0])
            _ffmpeg_version_cache = None
        _insert_archive(key)
    import yt_dlp  # noqa: PLC0415
    if stamp is not None:
        _loaded_archive_stamp = stamp
    _install_ffmpeg_shim(yt_dlp)
    _install_youtube_helpers(yt_dlp)
    return yt_dlp


def archive_version(archive_path: str) -> str:
    """Read yt_dlp/version.py from a zipapp without importing yt-dlp."""
    if not archive_path:
        return ""
    path = os.path.abspath(os.path.expanduser(archive_path))
    try:
        if zipfile.is_zipfile(path):
            with zipfile.ZipFile(path) as zf:
                raw = zf.read("yt_dlp/version.py").decode("utf-8", "replace")
        elif os.path.isfile(os.path.join(path, "yt_dlp", "version.py")):
            with open(os.path.join(path, "yt_dlp", "version.py"), "r", encoding="utf-8", errors="replace") as f:
                raw = f.read()
        else:
            return ""
    except Exception:
        return ""
    match = re.search(r"__version__\s*=\s*['\"]([^'\"]+)['\"]", raw)
    return match.group(1) if match else ""


def _options(req: dict) -> dict:
    opts = req.get("options")
    return opts if isinstance(opts, dict) else {}


def _cookie_path(req: dict) -> str:
    path = req.get("cookiesPath") or _options(req).get("cookiesPath") or ""
    if path and os.path.isfile(path):
        return os.path.abspath(path)
    return ""


def _archive_path(req: dict) -> str:
    path = req.get("archivePath") or _options(req).get("archivePath") or ""
    if path:
        parent = os.path.dirname(os.path.abspath(path))
        if parent:
            os.makedirs(parent, exist_ok=True)
        return os.path.abspath(path)
    return ""


def _apply_common(opts: dict, req: dict, logger: HostLogger) -> dict:
    o = _options(req)
    opts.update({
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "logger": logger,
        "color": {"stdout": "no_color", "stderr": "no_color"},
        "noplaylist": True,
        "retries": 1,
        "fragment_retries": 1,
        "socket_timeout": 15,
        "nocheckcertificate": False,
    })
    cookie = _cookie_path(req)
    if cookie and o.get("cookies", o.get("cookiesEnabled", False)):
        opts["cookiefile"] = cookie
    user_agent = (o.get("userAgent") or "").strip()
    if o.get("userAgentEnabled") and user_agent:
        opts["http_headers"] = {"User-Agent": user_agent}
    proxy = (o.get("proxyURL") or "").strip()
    if o.get("proxyEnabled") and proxy:
        opts["proxy"] = proxy
    if o.get("forceIPv4"):
        opts["source_address"] = "0.0.0.0"
    if o.get("restrictFilenames"):
        opts["restrictfilenames"] = True
    try:
        fragments = int(o.get("concurrentFragments") or 1)
    except Exception:
        fragments = 1
    if fragments > 1:
        opts["concurrent_fragment_downloads"] = min(fragments, 32)
    if o.get("rateLimitEnabled"):
        try:
            kbps = int(str(o.get("maxRateKbps") or "0").strip())
        except Exception:
            kbps = 0
        if 1 <= kbps <= 1_000_000:
            opts["ratelimit"] = kbps * 1024
    if int(o.get("playlistEnd") or 0) > 0:
        opts["playlistend"] = int(o["playlistEnd"])
    return opts


def _split_langs(value: str) -> list[str]:
    langs = [part.strip() for part in (value or "").split(",") if part.strip()]
    return langs or ["en.*", ".*-orig"]


def _apply_subtitles(opts: dict, o: dict) -> None:
    if not o.get("writeSubtitles"):
        return
    opts["writesubtitles"] = True
    if o.get("autoSubtitles"):
        opts["writeautomaticsub"] = True
        if not o.get("autoTranslatedSubtitles", False):
            args = dict(opts.get("extractor_args") or {})
            yt = dict(args.get("youtube") or {})
            yt["skip"] = ["translated_subs"]
            args["youtube"] = yt
            opts["extractor_args"] = args
    opts["subtitleslangs"] = _split_langs(o.get("subtitleLanguages") or "")


def _apply_extras(opts: dict, o: dict) -> None:
    _apply_subtitles(opts, o)
    if o.get("writeThumbnail"):
        opts["writethumbnail"] = True


def _friendly_error(exc: BaseException) -> str:
    text = clean_text(exc)
    text = re.sub(r"^ERROR:\s*", "", text)
    if "ffmpeg is not installed" in text or "ffprobe and ffmpeg not found" in text:
        text += (
            " This build has no FFmpeg: choose a single-file format or an on-device "
            "H.264/AV1 MP4 + M4A merge, and avoid templates that remux or extract audio."
        )
    if "Requested format is not available" in text:
        text = (
            "The requested format is not available for this media. Pick another format; "
            "this build only supports single-file streams and on-device MP4 + M4A merging."
        )
    if "No supported JavaScript runtime" in text:
        text = (
            "YouTube requested a JavaScript challenge solver, which is unavailable in this "
            "embedded build. Try again, update yt-dlp, or use another site."
        )
    return text[:900]


class HostError(Exception):
    pass


# ---------------------------------------------------------------------------
# Normalisation of yt-dlp info
# ---------------------------------------------------------------------------

def _pick_thumbnail(info: dict) -> str:
    thumb = info.get("thumbnail")
    if thumb:
        return str(thumb)
    thumbs = info.get("thumbnails") or []
    best = None
    best_score = -1
    for item in thumbs:
        if not isinstance(item, dict) or not item.get("url"):
            continue
        score = (item.get("width") or 0) * (item.get("height") or 0)
        if score >= best_score:
            best_score = score
            best = item["url"]
    if best:
        return str(best)
    if info.get("id") and (info.get("ie_key") == "Youtube" or info.get("extractor_key") == "Youtube"):
        return f"https://i.ytimg.com/vi/{info['id']}/mqdefault.jpg"
    return ""


def _num(value):
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, (int, float)):
        return value
    try:
        return float(value)
    except Exception:
        return None


_AUDIO_ONLY_EXTS = {
    "m4a", "m4b", "mp3", "aac", "flac", "opus", "ogg", "oga",
    "wav", "weba", "mka", "mp2", "wma", "alac", "aiff", "aif",
}


def _codec_state(value) -> str:
    """Classify a yt-dlp codec field as present, explicit 'none', or unknown.

    Some extractors omit vcodec/acodec entirely for generic single-file media.
    yt-dlp leaves those fields as None, which must not be confused with the
    explicit string 'none' it uses for separate video-only or audio-only streams.
    """
    if value is None:
        return "unknown"
    text = str(value).strip().lower()
    if text in ("", "unknown", "unknown_video", "unknown_audio"):
        return "unknown"
    if text == "none":
        return "none"
    return "present"


def _format_ext(fmt: dict) -> str:
    ext = str(fmt.get("ext") or "").strip().lower()
    if ext:
        return ext
    url = str(fmt.get("url") or "")
    if not url:
        return ""
    base = os.path.basename(urlsplit(url).path)
    if "." not in base:
        return ""
    return base.rsplit(".", 1)[-1].strip().lower()


def _normalize_format(fmt: dict) -> dict | None:
    fid = fmt.get("format_id")
    if fid is None:
        return None
    v_state = _codec_state(fmt.get("vcodec"))
    a_state = _codec_state(fmt.get("acodec"))
    ext = _format_ext(fmt)
    audio_container = ext in _AUDIO_ONLY_EXTS

    if v_state == "unknown" and a_state == "unknown":
        # Generic single-file media with no codec metadata: audio-only for
        # audio containers, otherwise assume a normal muxed video file.
        has_video = not audio_container
        has_audio = True
    elif v_state == "unknown":
        if a_state == "none":
            has_video, has_audio = True, False
        else:
            has_video, has_audio = not audio_container, True
    elif a_state == "unknown":
        if v_state == "none":
            has_video, has_audio = False, True
        else:
            has_video, has_audio = True, True
    else:
        has_video = v_state != "none"
        has_audio = a_state != "none"

    vcodec = str(fmt.get("vcodec") or "").strip()
    acodec = str(fmt.get("acodec") or "").strip()
    if _codec_state(vcodec) != "present":
        vcodec = ""
    if _codec_state(acodec) != "present":
        acodec = ""
    return {
        "formatId": str(fid),
        "formatNote": str(fmt.get("format_note") or ""),
        "ext": ext,
        "width": _num(fmt.get("width")),
        "height": _num(fmt.get("height")),
        "fps": _num(fmt.get("fps")),
        "vcodec": vcodec,
        "acodec": acodec,
        "videoExt": str(fmt.get("video_ext") or ""),
        "audioExt": str(fmt.get("audio_ext") or ""),
        "resolution": str(fmt.get("resolution") or ""),
        "format": str(fmt.get("format") or ""),
        "filesize": _num(fmt.get("filesize")),
        "filesizeApprox": _num(fmt.get("filesize_approx")),
        "tbr": _num(fmt.get("tbr")),
        "vbr": _num(fmt.get("vbr")),
        "abr": _num(fmt.get("abr")),
        "asr": _num(fmt.get("asr")),
        "protocol": str(fmt.get("protocol") or "https"),
        "dynamicRange": str(fmt.get("dynamic_range") or ""),
        "hasVideo": has_video,
        "hasAudio": has_audio,
        "isProgressive": has_video and has_audio,
        "isVideoOnly": has_video and not has_audio,
        "isAudioOnly": has_audio and not has_video,
    }


def _normalize_video(info: dict) -> dict:
    formats = []
    seen = set()
    for fmt in info.get("formats") or []:
        nf = _normalize_format(fmt) if isinstance(fmt, dict) else None
        if not nf or nf["formatId"] in seen:
            continue
        seen.add(nf["formatId"])
        formats.append(nf)
    description = clean_text(info.get("description") or "")
    if len(description) > 1600:
        description = description[:1597].rstrip() + "..."
    return {
        "id": str(info.get("id") or ""),
        "title": str(info.get("title") or info.get("fulltitle") or "Untitled"),
        "fulltitle": str(info.get("fulltitle") or info.get("title") or ""),
        "description": description,
        "thumbnail": _pick_thumbnail(info),
        "uploader": str(info.get("uploader") or info.get("channel") or ""),
        "uploaderId": str(info.get("uploader_id") or ""),
        "duration": _num(info.get("duration")),
        "viewCount": _num(info.get("view_count")),
        "likeCount": _num(info.get("like_count")),
        "uploadDate": str(info.get("upload_date") or ""),
        "webpageUrl": str(info.get("webpage_url") or ""),
        "originalUrl": str(info.get("original_url") or ""),
        "extractor": str(info.get("extractor") or ""),
        "extractorKey": str(info.get("extractor_key") or info.get("extractor") or ""),
        "playlist": str(info.get("playlist") or ""),
        "playlistIndex": _num(info.get("playlist_index")),
        "liveStatus": str(info.get("live_status") or ""),
        "formats": formats,
    }


def _normalize_playlist_entry(entry: dict) -> dict | None:
    if not isinstance(entry, dict):
        return None
    url = entry.get("webpage_url") or entry.get("url") or ""
    if entry.get("ie_key") == "Youtube" and entry.get("id") and not str(url).startswith("http"):
        url = f"https://www.youtube.com/watch?v={entry['id']}"
    if not entry.get("id") and not entry.get("title"):
        return None
    return {
        "id": str(entry.get("id") or url or entry.get("title") or ""),
        "title": str(entry.get("title") or "Untitled"),
        "url": str(url),
        "uploader": str(entry.get("uploader") or entry.get("channel") or ""),
        "duration": _num(entry.get("duration")),
        "thumbnail": _pick_thumbnail(entry),
    }


def _normalize_playlist(info: dict) -> dict:
    entries = []
    for entry in info.get("entries") or []:
        ne = _normalize_playlist_entry(entry)
        if ne:
            entries.append(ne)
    return {
        "title": str(info.get("title") or "Playlist"),
        "uploader": str(info.get("uploader") or info.get("channel") or ""),
        "webpageUrl": str(info.get("webpage_url") or info.get("original_url") or ""),
        "extractorKey": str(info.get("extractor_key") or info.get("extractor") or ""),
        "playlistCount": int(_num(info.get("playlist_count")) or len(entries)),
        "entries": entries,
    }


# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

def _ffmpeg_version_summary() -> str:
    global _ffmpeg_version_cache
    if _ffmpeg_version_cache is not None:
        return _ffmpeg_version_cache
    if not ffmpeg_bridge_available():
        return ""
    try:
        rc, out, err = _run_ffmpeg_backend(["ffmpeg", "-version"])
    except Exception:
        return ""
    match = re.search(r"ffmpeg version (\S+)", (out or "") + "\n" + (err or ""))
    if match:
        _ffmpeg_version_cache = match.group(1)
    elif rc == 0:
        _ffmpeg_version_cache = "in-process FFmpeg"
    return _ffmpeg_version_cache or ""


def _js_runtime_summary() -> str:
    try:
        import imbellis_youtube  # noqa: PLC0415
        return "JavaScriptCore" if imbellis_youtube.js_available() else "Unavailable"
    except Exception:
        return "Unavailable"


def action_version(req: dict) -> None:
    active = req.get("ytdlpPath") or ""
    result = {
        "type": "result",
        "requestId": req.get("requestId") or "",
        "version": archive_version(active),
        "archive": active,
        "pythonVersion": platform.python_version(),
        "ytdlpLoaded": "yt_dlp" in sys.modules,
        "machine": platform.machine(),
        "system": platform.system(),
        "sslVersion": "",
        "ffmpegVersion": _ffmpeg_version_summary(),
        "jsRuntime": _js_runtime_summary(),
    }
    try:
        import ssl  # noqa: PLC0415
        result["sslVersion"] = ssl.OPENSSL_VERSION
    except Exception as exc:  # pragma: no cover - platform dependent
        result["sslError"] = clean_text(exc)
    emit(result)


def action_analyze(req: dict) -> None:
    request_id = req.get("requestId") or ""
    url = (req.get("url") or "").strip()
    if not url:
        raise HostError("No link was provided.")
    yt_dlp = load_ytdlp(req.get("ytdlpPath") or "")
    logger = HostLogger(None, bool(_options(req).get("debug")))
    opts = _apply_common({
        "skip_download": True,
        "extract_flat": "in_playlist",
        "noplaylist": False,
        "ignoreerrors": False,
        "writethumbnail": False,
        "writesubtitles": False,
    }, req, logger)
    emit({"type": "status", "requestId": request_id, "phase": "analyzing", "message": "Fetching media info"})

    def _cancel_hook(_d):
        if should_cancel():
            from yt_dlp.utils import DownloadCancelled  # noqa: PLC0415
            raise DownloadCancelled("Cancelled")

    opts["progress_hooks"] = [_cancel_hook]
    with yt_dlp.YoutubeDL(opts) as ydl:
        info = ydl.extract_info(url, download=False)
    if not info:
        raise HostError("No media information was returned for this link.")

    is_playlist = info.get("_type") in ("playlist", "multi_video") or (
        info.get("entries") is not None and info.get("_type") != "url"
    )
    if is_playlist:
        playlist = _normalize_playlist(info)
        if not playlist["entries"]:
            raise HostError("This playlist is empty or its entries could not be read.")
        emit({
            "type": "result",
            "requestId": request_id,
            "kind": "playlist",
            "playlist": playlist,
        })
    else:
        video = _normalize_video(info)
        if not video["formats"]:
            raise HostError("No downloadable formats were found for this media.")
        emit({
            "type": "result",
            "requestId": request_id,
            "kind": "video",
            "video": video,
        })


class ProgressThrottle:
    def __init__(self, min_interval: float = 0.18):
        self.min_interval = min_interval
        self.last_emit = 0.0
        self.last_percent = -1

    def ready(self, percent: float, force: bool = False) -> bool:
        now = time.monotonic()
        if force or now - self.last_emit >= self.min_interval or abs(percent - self.last_percent) >= 1.0:
            self.last_emit = now
            self.last_percent = percent
            return True
        return False


FILE_PART_RE = re.compile(r"^(.*)\.f([^.]+)\.([A-Za-z0-9]+)$")


def _part_role(filename: str, plan: dict, media_type: str) -> str:
    base = os.path.basename(filename)
    match = FILE_PART_RE.match(base)
    ext = os.path.splitext(base)[1].lower().lstrip(".")
    fid = ""
    if match:
        fid = match.group(2)
        ext = match.group(3).lower()
        if plan.get("videoFormatID") and fid == str(plan["videoFormatID"]):
            return "video"
        if plan.get("audioFormatID") and fid == str(plan["audioFormatID"]):
            return "audio"
    if ext in _AUDIO_EXTS:
        return "audio"
    if ext in _VIDEO_EXTS:
        return "video"
    return "audio" if media_type == "audio" else "video"


def _build_groups(files: list[str], plan: dict, media_type: str, output_dirs: list[str]) -> list[dict]:
    groups: dict[str, dict] = {}
    order: list[str] = []
    for path in files:
        name = os.path.basename(path)
        match = FILE_PART_RE.match(name)
        if match:
            base = os.path.join(os.path.dirname(path), match.group(1))
            role = _part_role(path, plan, media_type)
        else:
            base, _ = os.path.splitext(path)
            role = "single"
        if base not in groups:
            groups[base] = {"base": base, "files": [], "parts": {"video": [], "audio": []}, "sidecars": []}
            order.append(base)
        group = groups[base]
        if path not in group["files"]:
            group["files"].append(path)
        if role in ("video", "audio"):
            group["parts"][role].append(path)

    seen_all = set(files)
    scan_dirs = {os.path.dirname(p) for p in files}
    for d in output_dirs:
        if d and os.path.isdir(d):
            scan_dirs.add(d)
    all_files_by_dir: dict[str, list[str]] = {}
    for d in scan_dirs:
        try:
            all_files_by_dir[d] = [os.path.join(d, n) for n in os.listdir(d)]
        except Exception:
            all_files_by_dir[d] = []

    result = []
    for base in order:
        group = groups[base]
        dirname = os.path.dirname(base)
        prefix = os.path.basename(base) + "."
        sidecars = []
        for candidate in all_files_by_dir.get(dirname, []):
            if candidate in seen_all:
                continue
            cname = os.path.basename(candidate)
            if cname.startswith(prefix) and not cname.endswith((".part", ".ytdl", ".temp", ".tmp")):
                sidecars.append(candidate)
        group["sidecars"] = sorted(set(sidecars))
        # Auto selectors do not carry explicit format ids. If a group ended up
        # with two "video-like" parts (for example an MP4 video and a WebM audio
        # stream), keep the best video container as video and treat the other
        # part as audio so Swift can still try to merge them.
        video_parts = group["parts"]["video"]
        audio_parts = group["parts"]["audio"]
        if (
            not audio_parts
            and len(video_parts) >= 2
            and not plan.get("videoFormatID")
            and not plan.get("audioFormatID")
        ):
            def _ext(path: str) -> str:
                return os.path.splitext(path)[1].lower().lstrip(".")
            preferred = next((p for p in video_parts if _ext(p) in ("mp4", "m4v", "mov")), video_parts[0])
            other = next(p for p in video_parts if p != preferred)
            video_parts = [preferred]
            audio_parts = [other]
        video = video_parts[0] if video_parts else None
        audio = audio_parts[0] if audio_parts else None
        result.append({
            "base": base,
            "files": group["files"],
            "video": video,
            "audio": audio,
            "sidecars": group["sidecars"],
        })
    return result


def _scan_sidecars_for_single(files: list[str], dirs: list[str]) -> list[str]:
    """Compatibility helper kept for callers that only need sidecar paths."""
    return sorted({p for g in _build_groups(files, {}, "video", dirs) for p in g["sidecars"]})


def _safe_folder_name(name: str) -> str:
    """Mirrors Swift's DisplayFormat.folderName for per-item playlist folders."""
    cleaned = re.sub(r'[/\\:*?"<>|\n\r\t]+', " ", str(name or ""))
    cleaned = " ".join(cleaned.split())[:80].strip()
    if cleaned in ("", ".", ".."):
        return "Playlist"
    return cleaned


def _safe_folder_name(name: str) -> str:
    """Mirrors Swift's DisplayFormat.folderName for per-item playlist folders."""
    cleaned = re.sub(r'[/\\:*?"<>|\n\r\t]+', " ", str(name or ""))
    cleaned = " ".join(cleaned.split())[:80].strip()
    if cleaned in ("", ".", ".."):
        return "Playlist"
    return cleaned


def _snapshot_files(output_dir: str) -> set[str]:
    found: set[str] = set()
    if output_dir and os.path.isdir(output_dir):
        for root, _dirs, names in os.walk(output_dir):
            for name in names:
                found.add(os.path.join(root, name))
    return found


_PP_LABELS = {
    "Merger": "Merging video and audio with FFmpeg",
    "FFmpegMerger": "Merging video and audio with FFmpeg",
    "FFmpegExtractAudio": "Extracting audio with FFmpeg",
    "FFmpegVideoConvertor": "Converting video with FFmpeg",
    "FFmpegVideoRemuxer": "Remuxing video with FFmpeg",
    "FFmpegAudioConvertor": "Converting audio with FFmpeg",
    "FFmpegEmbedSubtitle": "Embedding subtitles into the media file",
    "EmbedThumbnail": "Embedding thumbnail artwork",
    "FFmpegMetadata": "Embedding metadata and chapters",
    "FFmpegThumbnailsConvertor": "Converting thumbnail with FFmpeg",
    "FFmpegSubtitlesConvertor": "Converting subtitles with FFmpeg",
    "FFmpegSplitChapters": "Splitting media by chapters with FFmpeg",
    "SponsorBlock": "Querying SponsorBlock segments",
    "ModifyChapters": "Removing marked segments with FFmpeg",
    "MoveFiles": "Finalizing downloaded files",
}


class DownloadRun:
    """Collects progress and final outputs for one yt-dlp invocation."""

    def __init__(self, task_id: str, plan: dict, media_type: str, output_dir: str, logger: HostLogger):
        self.task_id = task_id
        self.plan = plan or {}
        self.media_type = media_type
        self.output_dir = output_dir
        self.logger = logger
        self.throttle = ProgressThrottle()
        self.finished_parts: list[str] = []
        self.pp_files: dict = {}
        self.pp_order: list = []
        self.touched_files: list[str] = []
        self.snapshot = _snapshot_files(output_dir)

    def _touch(self, path: str) -> None:
        if path and path not in self.touched_files:
            self.touched_files.append(path)

    def _check_cancel(self) -> None:
        if should_cancel():
            from yt_dlp.utils import DownloadCancelled  # noqa: PLC0415
            raise DownloadCancelled("Cancelled by user")

    def progress_hook(self, d: dict) -> None:
        raw_filename = d.get("filename") or ""
        tmp_filename = d.get("tmpfilename") or ""
        filename = raw_filename or tmp_filename
        if filename and _is_sidecar_filename(filename):
            self._check_cancel()
            return
        # Record paths before the cancel check so a pause/cancel arriving on the
        # first hook can still preserve or clean up this task's files.
        if raw_filename:
            self._touch(raw_filename)
        if tmp_filename:
            self._touch(tmp_filename)
        self._check_cancel()
        status = d.get("status")
        info = d.get("info_dict") or {}
        if status == "downloading":
            total = _num(d.get("total_bytes")) or _num(d.get("total_bytes_estimate"))
            downloaded = _num(d.get("downloaded_bytes")) or 0
            if total and total > 0:
                percent = max(0.0, min(100.0, downloaded * 100.0 / total))
            else:
                text = clean_text(d.get("_percent_str") or "").replace("%", "")
                try:
                    percent = max(0.0, min(100.0, float(text)))
                except Exception:
                    percent = 0.0
            role = _part_role(filename, self.plan, self.media_type) if filename else (
                "audio" if self.media_type == "audio" else "video")
            if self.throttle.ready(percent):
                emit({
                    "type": "progress",
                    "taskId": self.task_id,
                    "status": "downloading",
                    "phase": role,
                    "percent": round(percent, 2),
                    "downloadedBytes": int(downloaded),
                    "totalBytes": int(total) if total else None,
                    "speed": _num(d.get("speed")),
                    "eta": _num(d.get("eta")),
                    "fragmentIndex": d.get("fragment_index"),
                    "fragmentCount": d.get("fragment_count"),
                    "playlistIndex": info.get("playlist_index"),
                    "playlistCount": info.get("n_entries") or info.get("playlist_count"),
                    "title": info.get("title") or "",
                    "filename": os.path.basename(filename) if filename else "",
                    "filePath": filename,
                })
        elif status == "finished":
            if filename and filename not in self.finished_parts:
                self.finished_parts.append(filename)
            emit({
                "type": "file",
                "taskId": self.task_id,
                "filename": filename,
                "totalBytes": int(_num(d.get("total_bytes")) or 0) or None,
            })

    def pp_hook(self, d: dict) -> None:
        self._check_cancel()
        status = d.get("status")
        pp = str(d.get("postprocessor") or "")
        info = d.get("info_dict") or {}
        if status == "started":
            label = _PP_LABELS.get(pp)
            if label:
                emit({
                    "type": "status", "taskId": self.task_id, "phase": "postprocessing",
                    "message": label, "postprocessor": pp,
                })
            return
        if status != "finished":
            return
        filepath = info.get("filepath")
        if not filepath:
            return
        key = (info.get("playlist_index"), info.get("id") or os.path.basename(filepath))
        if key not in self.pp_files:
            self.pp_order.append(key)
        self.pp_files[key] = filepath

    def final_outputs(self) -> list[str]:
        finals: list[str] = []
        seen: set[str] = set()

        def add(path: str | None) -> None:
            if not path or path in seen:
                return
            if not os.path.isfile(path) or _is_sidecar_filename(path):
                return
            seen.add(path)
            finals.append(path)

        for key in self.pp_order:
            add(self.pp_files.get(key))
        if not finals:
            for path in self.finished_parts:
                add(path)
        if not finals:
            after = _snapshot_files(self.output_dir) - self.snapshot
            claimed: set[str] = set()
            with _active_runs_lock:
                for other in _active_runs.values():
                    if other is self:
                        continue
                    claimed.update(other.touched_files)
                    claimed.update(other.finished_parts)
                    claimed.update(other.pp_files.values())
            for path in sorted(after):
                if path in claimed:
                    continue
                name = os.path.basename(path)
                if name.endswith((".part", ".ytdl", ".temp", ".tmp")) or ".part-Frag" in name:
                    continue
                add(path)
        return finals

    def allow_empty(self) -> bool:
        return False


def _part_role(filename: str, plan: dict, media_type: str) -> str:
    base = os.path.basename(filename)
    match = FILE_PART_RE.match(base)
    ext = os.path.splitext(base)[1].lower().lstrip(".")
    fid = ""
    if match:
        fid = match.group(2)
        ext = match.group(3).lower()
        if plan.get("videoFormatID") and fid == str(plan["videoFormatID"]):
            return "video"
        if plan.get("audioFormatID") and fid == str(plan["audioFormatID"]):
            return "audio"
    if ext in _AUDIO_EXTS:
        return "audio"
    if ext in _VIDEO_EXTS:
        return "video"
    return "audio" if media_type == "audio" else "video"


def _build_download_argv(req: dict, output_dir: str) -> list[str]:
    """Build the equivalent yt-dlp CLI arguments for a standard download.

    Running everything through `parse_options()` keeps yt-dlp's own option
    validation, postprocessor wiring and merge behaviour instead of duplicating
    them in Swift.
    """
    o = _options(req)
    plan = req.get("plan") if isinstance(req.get("plan"), dict) else {}
    media_type = "audio" if (req.get("mediaType") == "audio" or plan.get("mediaType") == "audio") else "video"
    url = (req.get("url") or "").strip()

    args: list[str] = ["--newline", "--no-colors", "-P", output_dir]
    outtmpl = req.get("outputTemplate") or "%(title).200B [%(id)s].%(ext)s"
    playlist_folder = str(req.get("playlistFolder") or "").strip()
    if playlist_folder:
        outtmpl = _safe_folder_name(playlist_folder) + "/" + outtmpl
    elif req.get("playlistSubdirectory"):
        outtmpl = "%(playlist_title,playlist|Playlist)s/" + outtmpl
    if req.get("subdirectoryExtractor") and req.get("extractor"):
        outtmpl = _safe_folder_name(str(req["extractor"])) + "/" + outtmpl
    args += ["-o", outtmpl]

    selector = str(plan.get("selector") or req.get("selector") or "").strip()
    if not selector:
        selector = "bestaudio[ext=m4a]/bestaudio" if media_type == "audio" else "best[ext=mp4]/best"
    args += ["-f", selector]

    playlist_items = str(req.get("playlistItems") or "").strip()
    if playlist_items:
        args += ["--playlist-items", playlist_items]
    else:
        args += ["--no-playlist"]

    args.append("--no-mtime")
    cookie = _cookie_path(req)
    if cookie and o.get("cookiesEnabled", o.get("cookies", False)):
        args += ["--cookies", cookie]
    user_agent = str(o.get("userAgent") or "").strip()
    if o.get("userAgentEnabled") and user_agent:
        args += ["--add-header", f"User-Agent:{user_agent}"]
    proxy = str(o.get("proxyURL") or "").strip()
    if o.get("proxyEnabled") and proxy:
        args += ["--proxy", proxy]
    if o.get("forceIPv4"):
        args.append("-4")
    if o.get("restrictFilenames"):
        args.append("--restrict-filenames")
    try:
        fragments = int(o.get("concurrentFragments") or 1)
    except Exception:
        fragments = 1
    if fragments > 1:
        args += ["-N", str(min(fragments, 32))]
    if o.get("rateLimitEnabled"):
        try:
            kbps = int(str(o.get("maxRateKbps") or "0").strip())
        except Exception:
            kbps = 0
        if 1 <= kbps <= 1_000_000:
            args += ["-r", f"{kbps}K"]
    archive = _archive_path(req)
    if archive and o.get("useDownloadArchive"):
        args += ["--download-archive", archive]
    if o.get("debugLogging", o.get("debug")):
        args.append("-v")

    # Subtitles: write, embed, or both.
    write_subs = bool(o.get("writeSubtitles"))
    embed_subs = bool(o.get("embedSubtitles"))
    if write_subs or embed_subs:
        if embed_subs:
            args.append("--embed-subs")
        if o.get("autoSubtitles"):
            args.append("--write-auto-subs")
            if not o.get("autoTranslatedSubtitles", False):
                args += ["--extractor-args", "youtube:skip=translated_subs"]
        langs = str(o.get("subtitleLanguages") or "en.*,.*-orig").strip()
        if langs:
            args += ["--sub-langs", langs]
        if (not embed_subs and write_subs) or (embed_subs and o.get("keepSubtitleFiles")):
            args.append("--write-subs")
        sub_fmt = str(o.get("convertSubtitleFormat") or "none").lower()
        if sub_fmt in ("ass", "lrc", "srt", "vtt"):
            args += ["--convert-subs", sub_fmt]

    # Thumbnails and metadata.
    if o.get("writeThumbnail"):
        args.append("--write-thumbnail")
    if o.get("embedThumbnail"):
        args.append("--embed-thumbnail")
    if o.get("embedMetadata"):
        args.append("--embed-metadata")
        if media_type == "video":
            args.append("--embed-chapters")
        else:
            # Imbellis's audio metadata mapping.
            args += [
                "--parse-metadata", "%(release_year,upload_date)s:%(meta_date)s",
                "--parse-metadata", "%(album,title)s:%(meta_album)s",
                "--parse-metadata", "%(track_number,playlist_index,0)d:%(meta_track)s",
            ]

    # Audio extraction / conversion.
    if media_type == "audio":
        audio_fmt = str(o.get("audioFormat") or "m4a").lower()
        if audio_fmt != "original":
            if audio_fmt not in ("aac", "alac", "best", "flac", "m4a", "mp3", "opus", "vorbis", "wav"):
                audio_fmt = "m4a"
            args += ["-x", "--audio-format", audio_fmt, "--audio-quality", str(o.get("audioQuality") or "0")]
    else:
        container = str(o.get("videoContainer") or "auto").lower()
        if container == "mp4":
            args += ["--recode-video", "mp4"]
        elif container == "mkv":
            args += ["--remux-video", "mkv"]
        elif container == "webm":
            args += ["--remux-video", "webm"]

    if o.get("sponsorBlockEnabled"):
        cats = str(o.get("sponsorBlockCategories") or "default").strip() or "default"
        args += ["--sponsorblock-remove", cats]

    # Without the in-process FFmpeg bridge (development/Linux fallback), let
    # yt-dlp download separate streams and let the Swift AVFoundation merger
    # finish the job. The iOS app always has the bridge and never takes this path.
    if media_type == "video" and not ffmpeg_bridge_available():
        args.append("--allow-unplayable-formats")

    args.append(url)
    return args


def _parse_ydl_options(argv: list[str], run: DownloadRun, logger: HostLogger, *, template: bool):
    from yt_dlp import parse_options  # noqa: PLC0415

    err_buf = io.StringIO()
    out_buf = io.StringIO()
    prefix = "Invalid command template" if template else "Invalid download options"
    try:
        # redirect_stdout/stderr mutate process-global streams, so keep this short
        # section serialized when several downloads start at the same time.
        with _stdio_lock:
            with contextlib.redirect_stderr(err_buf), contextlib.redirect_stdout(out_buf):
                parsed = parse_options(argv)
    except SystemExit as exc:
        detail = clean_text(err_buf.getvalue()) or clean_text(out_buf.getvalue()) or "yt-dlp rejected the arguments"
        raise HostError(f"{prefix}: {detail}") from exc
    except Exception as exc:
        detail = clean_text(err_buf.getvalue()) or clean_text(exc)
        raise HostError(f"{prefix}: {detail}") from exc

    parser, parsed_opts, urls, ydl_opts = parsed
    ydl_opts["logger"] = logger
    ydl_opts["color"] = {"stdout": "no_color", "stderr": "no_color"}
    ydl_opts["quiet"] = True
    ydl_opts["no_warnings"] = not logger.debug_enabled
    ydl_opts["noprogress"] = True
    ydl_opts["progress_hooks"] = [run.progress_hook] + list(ydl_opts.get("progress_hooks") or [])
    ydl_opts["postprocessor_hooks"] = [run.pp_hook] + list(ydl_opts.get("postprocessor_hooks") or [])
    return parsed_opts, ydl_opts, urls


def _groups_for_final_outputs(finals: list[str], output_dirs: list[str]) -> list[dict]:
    """One group per final media file plus sidecars sharing its stem."""
    final_set = set(finals)
    scan_dirs = {os.path.dirname(p) for p in finals}
    for folder in output_dirs:
        if folder and os.path.isdir(folder):
            scan_dirs.add(folder)
    by_dir: dict[str, list[str]] = {}
    for folder in scan_dirs:
        try:
            by_dir[folder] = [os.path.join(folder, n) for n in os.listdir(folder)]
        except Exception:
            by_dir[folder] = []
    groups: list[dict] = []
    for path in finals:
        base, _ = os.path.splitext(path)
        prefix = os.path.basename(base) + "."
        sidecars = []
        for candidate in by_dir.get(os.path.dirname(path), []):
            if candidate in final_set:
                continue
            name = os.path.basename(candidate)
            if name.startswith(prefix) and not name.endswith((".part", ".ytdl", ".temp", ".tmp")):
                sidecars.append(candidate)
        groups.append({
            "base": base,
            "files": [path],
            "video": None,
            "audio": None,
            "sidecars": sorted(set(sidecars)),
        })
    return groups


def _cleanup_partial(files: list[str], output_dir: str) -> None:
    """Remove files belonging to this run, never other concurrent tasks.

    `files` contains paths touched by this DownloadRun (final names, `.part`
    paths, and finished parts). Directory-wide cleanup is intentionally avoided
    because concurrent downloads share the Video/Audio output folders.
    """
    by_dir: dict[str, set[str]] = {}
    for path in files:
        if not path:
            continue
        folder = os.path.dirname(path) or "."
        by_dir.setdefault(folder, set()).add(os.path.basename(path))
    for folder, bases in by_dir.items():
        if not os.path.isdir(folder):
            continue
        try:
            names = os.listdir(folder)
        except Exception:
            continue
        for name in names:
            full = os.path.join(folder, name)
            if not os.path.isfile(full) or _is_sidecar_filename(full):
                continue
            for base in bases:
                is_partial = (
                    name == base
                    or name.startswith(base + ".part")
                    or name.startswith(base + "-Frag")
                    or name.startswith(base + ".ytdl")
                    or name.startswith(base + ".temp")
                    or name.startswith(base + ".tmp")
                )
                if is_partial:
                    with contextlib.suppress(Exception):
                        os.remove(full)
                    break


def _is_cancel_exception(exc: BaseException) -> bool:
    name = type(exc).__name__
    return "Cancel" in name or "Canceled" in name or should_cancel()


def _run_ydl_download(yt_dlp, ydl_opts: dict, urls: list[str], run: DownloadRun, *, logger: HostLogger,
                      plan: dict, media_type: str, output_dir: str, archive_enabled: bool,
                      allow_empty: bool) -> None:
    task_id = run.task_id
    emit({"type": "status", "taskId": task_id, "phase": "starting", "message": "Starting yt-dlp"})
    paused = False
    cancelled = False
    with _active_runs_lock:
        _active_runs[id(run)] = run
    try:
        try:
            with yt_dlp.YoutubeDL(ydl_opts) as ydl:
                ydl.download(urls)
        except Exception as exc:
            if _is_cancel_exception(exc):
                if cancel_mode() == 2:
                    paused = True
                else:
                    cancelled = True
            else:
                raise

        if paused:
            # Keep .part/.ytdl files and downloaded parts so Resume can continue.
            emit({
                "type": "paused",
                "taskId": task_id,
                "files": sorted(set(run.touched_files + run.finished_parts)),
            })
            return

        if cancelled:
            _cleanup_partial(run.touched_files + run.finished_parts, output_dir)
            emit({
                "type": "cancelled",
                "taskId": task_id,
                "files": sorted(set(run.touched_files + run.finished_parts)),
            })
            return

        if logger.errors:
            # yt-dlp sometimes logs an error through its logger and returns without
            # raising (for example an HTTP 403 on one format). Never report success.
            _cleanup_partial(run.touched_files + run.finished_parts, output_dir)
            raise HostError(_friendly_error(HostError(logger.errors[-1])))

        finals = run.final_outputs()
        if not finals:
            if allow_empty:
                emit({"type": "done", "taskId": task_id, "files": [], "groups": [], "message": "Command completed"})
                return
            if archive_enabled:
                raise HostError("Already in the download archive, so nothing was downloaded.")
            raise HostError("yt-dlp finished without producing a downloadable file.")

        has_parts = any(FILE_PART_RE.match(os.path.basename(p)) for p in finals)
        if has_parts:
            # Separate streams from the no-FFmpeg fallback: Swift/AVFoundation merges.
            groups = _build_groups(finals, plan, media_type, [output_dir])
        else:
            groups = _groups_for_final_outputs(finals, [output_dir])
        emit({
            "type": "done",
            "taskId": task_id,
            "files": finals,
            "groups": groups,
            "mediaType": media_type,
        })
    finally:
        with _active_runs_lock:
            _active_runs.pop(id(run), None)


def action_download(req: dict) -> None:
    task_id = str(req.get("taskId") or "")
    url = (req.get("url") or "").strip()
    if not url:
        raise HostError("No link was provided for this download.")
    yt_dlp = load_ytdlp(req.get("ytdlpPath") or "")
    o = _options(req)
    logger = HostLogger(task_id, bool(o.get("debugLogging", o.get("debug"))))
    plan = req.get("plan") if isinstance(req.get("plan"), dict) else {}
    media_type = "audio" if (req.get("mediaType") == "audio" or plan.get("mediaType") == "audio") else "video"
    output_dir = os.path.abspath(req.get("outputDir") or ".")
    os.makedirs(output_dir, exist_ok=True)

    run = DownloadRun(task_id, plan, media_type, output_dir, logger)
    argv = _build_download_argv(req, output_dir)
    _, ydl_opts, urls = _parse_ydl_options(argv, run, logger, template=False)
    _run_ydl_download(
        yt_dlp, ydl_opts, urls or [url], run,
        logger=logger, plan=plan, media_type=media_type, output_dir=output_dir,
        archive_enabled=bool(o.get("useDownloadArchive")), allow_empty=False,
    )


def action_run_template(req: dict) -> None:
    task_id = str(req.get("taskId") or "")
    url = (req.get("url") or "").strip()
    template = (req.get("template") or "").strip()
    if not url:
        raise HostError("No link was provided for this command.")
    if not template:
        raise HostError("The command template is empty.")
    yt_dlp = load_ytdlp(req.get("ytdlpPath") or "")
    o = _options(req)
    logger = HostLogger(task_id, bool(o.get("debugLogging", o.get("debug"))))
    output_dir = os.path.abspath(req.get("outputDir") or ".")
    os.makedirs(output_dir, exist_ok=True)
    try:
        tokens = shlex.split(template)
    except ValueError as exc:
        raise HostError(f"Could not parse the command template: {exc}") from exc

    # Templates keep normal yt-dlp CLI semantics. With the in-process FFmpeg
    # bridge installed, -x / merging / remuxing / embedding all work.
    argv = [*tokens, "--newline", "--no-colors", "-P", output_dir]
    cookie = _cookie_path(req)
    if cookie and o.get("cookiesEnabled", o.get("cookies", False)):
        argv += ["--cookies", cookie]
    archive = _archive_path(req)
    if archive and o.get("useDownloadArchive"):
        argv += ["--download-archive", archive]
    if o.get("restrictFilenames"):
        argv.append("--restrict-filenames")
    if o.get("debugLogging", o.get("debug")) and "-v" not in tokens and "--verbose" not in tokens:
        argv.append("-v")
    argv.append(url)

    run = DownloadRun(task_id, {}, "video", output_dir, logger)
    parsed_opts, ydl_opts, urls = _parse_ydl_options(argv, run, logger, template=True)
    allow_empty = bool(getattr(parsed_opts, "simulate", False) or ydl_opts.get("skip_download"))
    _run_ydl_download(
        yt_dlp, ydl_opts, urls or [url], run,
        logger=logger, plan={}, media_type="video", output_dir=output_dir,
        archive_enabled=bool(o.get("useDownloadArchive")), allow_empty=allow_empty,
    )


ACTIONS = {
    "version": action_version,
    "analyze": action_analyze,
    "download": action_download,
    "run_template": action_run_template,
}


def handle(request_json: str) -> None:
    request_id = ""
    try:
        req = json.loads(request_json)
        if not isinstance(req, dict):
            raise HostError("Malformed request.")
        request_id = str(req.get("requestId") or req.get("taskId") or "")
        action = req.get("action")
        handler = ACTIONS.get(action)
        if handler is None:
            raise HostError(f"Unknown action: {action!r}")
        handler(req)
    except HostError as exc:
        emit({"type": "error", "requestId": request_id, "message": clean_text(exc), "detail": ""})
    except Exception as exc:  # noqa: BLE001 - boundary of the embedded interpreter
        message = _friendly_error(exc)
        detail = traceback.format_exc()
        if len(detail) > 4000:
            detail = detail[-4000:]
        emit({"type": "error", "requestId": request_id, "message": message, "detail": detail})


def main() -> None:  # pragma: no cover - small CLI helper for development
    """Development entry point: python3 imbellis_host.py '<json request>'."""
    if len(sys.argv) >= 2:
        handle(sys.argv[1])
        return
    for raw in sys.stdin:
        raw = raw.strip()
        if raw:
            handle(raw)


if __name__ == "__main__":
    main()
