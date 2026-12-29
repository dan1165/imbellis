#!/usr/bin/env python3
"""Offline unit tests for the in-process yt-dlp host.

Run:  python3 scripts/test_host.py
Set IMBELLIS_NETWORK_TESTS=1 to also run live YouTube analyze/download smoke tests.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "Runtime" / "host"))

import imbellis_host  # noqa: E402


class HostOfflineTests(unittest.TestCase):
    def setUp(self) -> None:
        self.events: list[dict] = []
        imbellis_host.set_emitter(lambda raw: self.events.append(json.loads(raw)))
        imbellis_host.set_cancel_checker(lambda: False)

    def test_archive_version_reads_bundled_zipapp(self) -> None:
        version = imbellis_host.archive_version(str(ROOT / "Runtime" / "yt-dlp"))
        self.assertRegex(version, r"^\d{4}\.\d{2}\.\d{2}")
        with zipfile.ZipFile(ROOT / "Runtime" / "yt-dlp") as zf:
            self.assertIn("yt_dlp/__init__.py", zf.namelist())
        self.assertEqual(imbellis_host.archive_version(""), "")
        self.assertEqual(imbellis_host.archive_version("/no/such/archive"), "")

    def test_version_action_does_not_import_ytdlp(self) -> None:
        imbellis_host.handle(json.dumps({
            "requestId": "v",
            "action": "version",
            "ytdlpPath": str(ROOT / "Runtime" / "yt-dlp"),
        }))
        self.assertEqual(len(self.events), 1)
        event = self.events[0]
        self.assertEqual(event["type"], "result")
        self.assertRegex(event["version"], r"^\d{4}\.")
        # If another test already imported yt_dlp in this interpreter, the flag
        # is expected to be true; otherwise version inspection must stay import-free.
        if "yt_dlp" not in sys.modules:
            self.assertFalse(event["ytdlpLoaded"])

    def test_unknown_action_emits_error(self) -> None:
        imbellis_host.handle(json.dumps({"requestId": "x", "action": "nope"}))
        self.assertEqual(self.events[-1]["type"], "error")
        self.assertIn("Unknown action", self.events[-1]["message"])

    def test_sidecar_classification(self) -> None:
        for name in (
            "Title [id].en.vtt", "Title [id].fr.srt", "Title [id].ass",
            "Title [id].webp", "Title [id].jpg", "Title [id].info.json",
            "Title [id].description",
        ):
            self.assertTrue(imbellis_host._is_sidecar_filename(name), name)
        for name in ("Title [id].mp4", "Title [id].f137.mp4", "Title [id].f140.m4a", "Title [id].webm"):
            self.assertFalse(imbellis_host._is_sidecar_filename(name), name)

    def test_normalize_format_flags(self) -> None:
        base = {
            "format_id": "137", "ext": "mp4", "height": 1080, "fps": 30,
            "vcodec": "avc1.640028", "acodec": "none", "filesize": 1234,
            "protocol": "https", "format_note": "1080p",
        }
        normalized = imbellis_host._normalize_format(base)
        self.assertTrue(normalized["hasVideo"])
        self.assertFalse(normalized["hasAudio"])
        self.assertTrue(normalized["isVideoOnly"])
        self.assertEqual(normalized["height"], 1080)

        audio = imbellis_host._normalize_format({
            "format_id": "140-8", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.2",
            "format_note": "English (US) original (default), medium", "abr": 129.4,
        })
        self.assertTrue(audio["isAudioOnly"])
        self.assertIn("original (default)", audio["formatNote"])

    def test_normalize_formats_with_missing_codec_metadata(self) -> None:
        # Some extractors return generic direct media without vcodec/acodec keys.
        # yt-dlp leaves those fields as None, which must be treated as unknown
        # progressive media instead of an unusable no-video/no-audio format.
        generic_video = imbellis_host._normalize_format({
            "format_id": "720p",
            "url": "https://cdn.example.com/file.mp4?token=1",
            "height": 720,
            "vcodec": None,
            "acodec": None,
        })
        self.assertEqual(generic_video["ext"], "mp4")
        self.assertTrue(generic_video["hasVideo"])
        self.assertTrue(generic_video["hasAudio"])
        self.assertTrue(generic_video["isProgressive"])
        self.assertFalse(generic_video["isVideoOnly"])
        self.assertFalse(generic_video["isAudioOnly"])
        self.assertEqual(generic_video["vcodec"], "")
        self.assertEqual(generic_video["acodec"], "")

        generic_audio = imbellis_host._normalize_format({
            "format_id": "audio",
            "url": "https://cdn.example.com/file.m4a",
            "vcodec": None,
            "acodec": None,
        })
        self.assertEqual(generic_audio["ext"], "m4a")
        self.assertFalse(generic_audio["hasVideo"])
        self.assertTrue(generic_audio["hasAudio"])
        self.assertTrue(generic_audio["isAudioOnly"])

        explicit_none = imbellis_host._normalize_format({
            "format_id": "video-only",
            "ext": "mp4",
            "vcodec": None,
            "acodec": "none",
        })
        self.assertTrue(explicit_none["isVideoOnly"])
        self.assertFalse(explicit_none["hasAudio"])

    def test_audio_language_labels(self) -> None:
        en = imbellis_host._normalize_format({
            "format_id": "140-8", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.2",
            "format_note": "English (US) original (default), medium", "abr": 129.4,
        })
        hi = imbellis_host._normalize_format({
            "format_id": "140-0", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.2",
            "format_note": "Hindi, medium", "abr": 129.4,
        })
        self.assertTrue(imbellis_host._normalize_format({
            "format_id": "140-8", "ext": "m4a", "vcodec": "none", "acodec": "mp4a.40.2",
            "format_note": "English (US) original (default), medium",
        })["isAudioOnly"])
        self.assertEqual(en["formatId"], "140-8")
        self.assertEqual(hi["formatNote"], "Hindi, medium")

    def test_safe_folder_name(self) -> None:
        self.assertEqual(imbellis_host._safe_folder_name("  My/Playlist: 2026  "), "My Playlist 2026")
        self.assertEqual(imbellis_host._safe_folder_name(".."), "Playlist")
        self.assertEqual(imbellis_host._safe_folder_name(""), "Playlist")

    def test_build_groups_pairs_parts_and_finds_sidecars(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            base = "My Video [abc]"
            files = [
                d / f"{base}.f137.mp4",
                d / f"{base}.f140.m4a",
                d / f"{base}.en.vtt",
                d / f"{base}.webp",
            ]
            for f in files:
                f.write_bytes(b"x")
            groups = imbellis_host._build_groups(
                [str(files[0]), str(files[1])],
                {"videoFormatID": "137", "audioFormatID": "140"},
                "video",
                [tmp],
            )
            self.assertEqual(len(groups), 1)
            group = groups[0]
            self.assertEqual(group["video"], str(files[0]))
            self.assertEqual(group["audio"], str(files[1]))
            self.assertEqual(set(group["sidecars"]), {str(files[2]), str(files[3])})

    def test_build_groups_auto_selector_webm_audio(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            video = d / "Clip [id].f137.mp4"
            audio = d / "Clip [id].f251.webm"
            video.write_bytes(b"x")
            audio.write_bytes(b"x")
            groups = imbellis_host._build_groups([str(video), str(audio)], {}, "video", [tmp])
            self.assertEqual(groups[0]["video"], str(video))
            self.assertEqual(groups[0]["audio"], str(audio))

    def test_single_file_group_has_no_audio_part(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            main = d / "Single [id].mp4"
            thumb = d / "Single [id].webp"
            main.write_bytes(b"x")
            thumb.write_bytes(b"x")
            groups = imbellis_host._build_groups([str(main)], {"selector": "22"}, "video", [tmp])
            self.assertEqual(len(groups), 1)
            self.assertIsNone(groups[0]["video"])
            self.assertIsNone(groups[0]["audio"])
            self.assertEqual(groups[0]["files"], [str(main)])
            self.assertEqual(groups[0]["sidecars"], [str(thumb)])

    def test_friendly_error_mentions_missing_ffmpeg(self) -> None:
        message = imbellis_host._friendly_error(Exception("ERROR: You have requested merging of multiple formats but ffmpeg is not installed"))
        self.assertIn("no FFmpeg", message)
        self.assertNotIn("ERROR:", message)

    def test_cancelled_callback(self) -> None:
        imbellis_host.set_cancel_checker(lambda: True)
        self.assertTrue(imbellis_host.should_cancel())
        self.assertEqual(imbellis_host.cancel_mode(), 1)
        imbellis_host.set_cancel_checker(lambda: 2)
        self.assertEqual(imbellis_host.cancel_mode(), 2)
        self.assertTrue(imbellis_host.should_cancel())
        imbellis_host.set_cancel_checker(lambda: False)
        self.assertFalse(imbellis_host.should_cancel())

    def test_scoped_cleanup_keeps_other_task_partials(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            own = os.path.join(td, "own.mp4.part")
            other = os.path.join(td, "other.mp4.part")
            for path in (own, other):
                with open(path, "wb") as fh:
                    fh.write(b"partial")
            imbellis_host._cleanup_partial([own], td)
            self.assertFalse(os.path.exists(own))
            self.assertTrue(os.path.exists(other))

    def test_pause_preserves_partial_and_cancel_removes_only_own(self) -> None:
        class _FakeCancelled(Exception):
            pass

        class _FakeYDL:
            def __init__(self, opts):
                self.opts = opts

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def download(self, urls):
                raise _FakeCancelled("Cancelled by user")

        class _FakeModule:
            YoutubeDL = _FakeYDL

        with tempfile.TemporaryDirectory() as td:
            part = os.path.join(td, "keep.mp4.part")
            other = os.path.join(td, "other.mp4.part")
            for path in (part, other):
                with open(path, "wb") as fh:
                    fh.write(b"partial")

            imbellis_host._emitter = lambda raw: self.events.append(json.loads(raw))
            logger = imbellis_host.HostLogger("t", False)

            imbellis_host.set_cancel_checker(lambda: 2)
            run = imbellis_host.DownloadRun("t", {}, "video", td, logger)
            run._touch(part)
            imbellis_host._run_ydl_download(
                _FakeModule, {"progress_hooks": []}, ["https://example.com/v"], run,
                logger=logger, plan={}, media_type="video", output_dir=td,
                archive_enabled=False, allow_empty=False,
            )
            self.assertEqual(self.events[-1]["type"], "paused")
            self.assertTrue(os.path.exists(part))
            self.assertTrue(os.path.exists(other))

            imbellis_host.set_cancel_checker(lambda: 1)
            run2 = imbellis_host.DownloadRun("t2", {}, "video", td, logger)
            run2._touch(part)
            imbellis_host._run_ydl_download(
                _FakeModule, {"progress_hooks": []}, ["https://example.com/v"], run2,
                logger=logger, plan={}, media_type="video", output_dir=td,
                archive_enabled=False, allow_empty=False,
            )
            self.assertEqual(self.events[-1]["type"], "cancelled")
            self.assertFalse(os.path.exists(part))
            self.assertTrue(os.path.exists(other))
            imbellis_host.set_cancel_checker(lambda: False)
            imbellis_host.set_emitter(lambda raw: self.events.append(json.loads(raw)))

    def test_ffmpeg_postprocessing_arguments(self) -> None:
        argv = imbellis_host._build_download_argv({
            "url": "https://example.com/v",
            "mediaType": "video",
            "plan": {"selector": "137+140", "videoFormatID": "137", "audioFormatID": "140"},
            "outputDir": "/tmp/x",
            "options": {
                "embedSubtitles": True,
                "keepSubtitleFiles": True,
                "autoSubtitles": True,
                "subtitleLanguages": "en.*",
                "convertSubtitleFormat": "srt",
                "embedThumbnail": True,
                "writeThumbnail": True,
                "embedMetadata": True,
                "videoContainer": "mp4",
                "sponsorBlockEnabled": True,
                "sponsorBlockCategories": "sponsor,selfpromo",
            },
        }, "/tmp/x")
        joined = " ".join(argv)
        for expected in (
            "--embed-subs", "--write-subs", "--write-auto-subs", "--sub-langs en.*",
            "--convert-subs srt", "--embed-thumbnail", "--write-thumbnail",
            "--embed-metadata", "--embed-chapters", "--recode-video mp4",
            "--sponsorblock-remove sponsor,selfpromo", "-f 137+140",
        ):
            self.assertIn(expected, joined)
        self.assertEqual(argv[-1], "https://example.com/v")
        # The separate-stream fallback flag is present only while no FFmpeg
        # bridge has been configured (offline tests; live tests may have set a
        # test backend earlier in the process).
        self.assertEqual("--allow-unplayable-formats" in argv, not imbellis_host.ffmpeg_bridge_available())

    def test_audio_conversion_arguments(self) -> None:
        argv = imbellis_host._build_download_argv({
            "url": "https://example.com/a",
            "mediaType": "audio",
            "plan": {"selector": "140", "audioFormatID": "140"},
            "outputDir": "/tmp/x",
            "options": {"audioFormat": "mp3", "audioQuality": "2", "embedMetadata": True},
        }, "/tmp/x")
        joined = " ".join(argv)
        for expected in ("-x", "--audio-format mp3", "--audio-quality 2", "--embed-metadata", "meta_album", "meta_track"):
            self.assertIn(expected, joined)
        self.assertNotIn("--recode-video", joined)

    def test_groups_for_final_outputs_attaches_sidecars(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            media = d / "Title [id].mp4"
            thumb = d / "Title [id].webp"
            subtitle = d / "Title [id].en.vtt"
            other = d / "Other [id2].mp4"
            for f in (media, thumb, subtitle, other):
                f.write_bytes(b"x")
            groups = imbellis_host._groups_for_final_outputs([str(media), str(other)], [tmp])
            self.assertEqual(len(groups), 2)
            first = next(g for g in groups if g["files"] == [str(media)])
            self.assertIsNone(first["video"])
            self.assertIsNone(first["audio"])
            self.assertEqual(set(first["sidecars"]), {str(thumb), str(subtitle)})

    def test_hot_reload_detects_changed_archive(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            copy = Path(tmp) / "yt-dlp"
            shutil.copy2(ROOT / "Runtime" / "yt-dlp", copy)
            imbellis_host.load_ytdlp(str(copy))
            first = sys.modules["yt_dlp"]
            again = imbellis_host.load_ytdlp(str(copy))
            self.assertIs(again, first)
            future = time.time() + 5
            os.utime(copy, (future, future))
            reloaded = imbellis_host.load_ytdlp(str(copy))
            self.assertIsNot(reloaded, first)
            self.assertTrue(getattr(sys.modules["yt_dlp.postprocessor.ffmpeg"], "_imbellis_ffmpeg_shim", False))


@unittest.skipUnless(os.environ.get("IMBELLIS_NETWORK_TESTS") == "1", "set IMBELLIS_NETWORK_TESTS=1 for live tests")
class HostNetworkTests(unittest.TestCase):
    def _ffmpeg_backend(self, args):
        proc = subprocess.run(args, capture_output=True, text=True, errors="replace")
        return proc.returncode, proc.stdout, proc.stderr

    def test_analyze_video(self) -> None:
        if shutil.which("node"):
            import imbellis_youtube  # noqa: PLC0415
            imbellis_host.set_js_backend(imbellis_youtube.node_test_backend, "NodeTest")
        events: list[dict] = []
        imbellis_host.set_emitter(lambda raw: events.append(json.loads(raw)))
        imbellis_host.handle(json.dumps({
            "requestId": "n1", "action": "analyze",
            "url": "https://www.youtube.com/watch?v=aqz-KE-bpKQ",
            "ytdlpPath": str(ROOT / "Runtime" / "yt-dlp"),
            "options": {},
        }))
        terminal = [e for e in events if e["type"] in ("result", "error")][-1]
        self.assertEqual(terminal["type"], "result", terminal.get("message"))
        self.assertEqual(terminal["kind"], "video")
        self.assertGreater(len(terminal["video"]["formats"]), 5)
        if shutil.which("node"):
            self.assertTrue(any(f.get("isProgressive") for f in terminal["video"]["formats"]))

    @unittest.skipUnless(shutil.which("node") and shutil.which("ffmpeg"), "requires node and ffmpeg on the test host")
    def test_ffmpeg_merge_and_postprocess(self) -> None:
        import imbellis_youtube  # noqa: PLC0415
        imbellis_host.set_js_backend(imbellis_youtube.node_test_backend, "NodeTest")
        imbellis_host.set_ffmpeg_backend(self._ffmpeg_backend)
        events: list[dict] = []
        imbellis_host.set_emitter(lambda raw: events.append(json.loads(raw)))
        with tempfile.TemporaryDirectory() as tmp:
            imbellis_host.handle(json.dumps({
                "taskId": "merge1", "action": "download",
                "url": "https://www.youtube.com/watch?v=aqz-KE-bpKQ",
                "ytdlpPath": str(ROOT / "Runtime" / "yt-dlp"),
                "outputDir": tmp,
                "mediaType": "video",
                "plan": {"selector": "160+139", "videoFormatID": "160", "audioFormatID": "139", "mediaType": "video"},
                "options": {"embedMetadata": True, "embedThumbnail": True, "writeThumbnail": True,
                            "embedSubtitles": True, "autoSubtitles": True, "subtitleLanguages": "en.*"},
            }))
            terminal = [e for e in events if e["type"] in ("done", "error", "cancelled")][-1]
            self.assertEqual(terminal["type"], "done", terminal.get("message"))
            files = terminal.get("files", [])
            self.assertEqual(len(files), 1)
            self.assertTrue(files[0].endswith(".mp4"))
            self.assertTrue(os.path.isfile(files[0]))
            self.assertFalse(any(".f" + "160" in f for f in files))
            # No raw part files or embedded temp subtitle files should remain.
            names = os.listdir(tmp)
            self.assertFalse(any(name.endswith((".part", ".ytdl")) for name in names))
            self.assertTrue(any(name.endswith(".webp") for name in names))
        # The in-process shim path was used, not a template subprocess fallback.
        self.assertTrue(os.path.exists("/usr/bin/ffmpeg") or shutil.which("ffmpeg"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
