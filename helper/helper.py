#!/usr/bin/env python3

import json
import os
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

from common import (
    APP_NAME,
    APP_VERSION,
    AppError,
    SCRIPT_DIR,
    VIDEO_ID_RE,
    atomic_copy,
    atomic_write_bytes,
    generate_request_id,
    iso_now,
    load_config,
    serialize_json,
    sweep_conflicts,
    to_int,
    to_native_path,
)

try:
    import musicbrainzngs
    import requests
    import yt_dlp
except ImportError as exc:
    print(f"必要なライブラリが不足しています: {exc}", file=sys.stderr)
    sys.exit(1)

HELPER_VERSION = APP_VERSION
BUNDLED_FFMPEG = SCRIPT_DIR / "bin" / "ffmpeg"
MB_DURATION_TOLERANCE_SEC = 15
MB_CONTACT_URL = "https://github.com/"
HTTP_UA = f"{APP_NAME}-PC-Helper/{HELPER_VERSION} (personal music-sync tool)"
TRACK_KEYS = [
    "video_id", "title", "artist", "album", "album_artist", "track_number",
    "year", "genre", "duration_sec", "source_url", "thumbnail_url",
    "audio_file", "musicbrainz", "metadata_source", "added_by", "added_at",
    "updated_at", "status", "error",
]

NM_MAX_MESSAGE_BYTES = 1024 * 1024
NM_HOST_MODE_ARGS = ("--native-messaging", "--host")
VIDEO_URL_RE = re.compile(r"(?:[?&]v=|youtu\.be/|/shorts/)([A-Za-z0-9_-]{11})")
QUEUE_KEYS = [
    "request_id", "type", "source_url", "target_id", "requested_by",
    "requested_at", "status", "processed_by", "processed_at", "error",
    "retry_count",
]
BRACKET_RE = re.compile(r"[（(\[【][^（）()\[\]【】]*[）)\]】]")
NOISE_WORDS_RE = re.compile(
    r"official|video|mv|pv|music|lyric|clip|hd|4k|short|full|フル|ver\.|remaster|audio|visual",
    re.IGNORECASE,
)
CHANNEL_TOPIC_RE = re.compile(r"\s*[-–]\s*Topic\s*$", re.IGNORECASE)


class HelperError(AppError):
    pass


class _SilentLogger:
    def debug(self, msg):
        pass

    def warning(self, msg):
        pass

    def error(self, msg):
        pass


def _emit_stdout(stage, percent, message):
    line = json.dumps(
        {"stage": stage, "percent": percent, "message": message},
        ensure_ascii=False,
    )
    print(line, flush=True)


_emit_sink = None


def set_emit_sink(sink):
    global _emit_sink
    _emit_sink = sink


def emit(stage, percent, message):
    sink = _emit_sink if _emit_sink is not None else _emit_stdout
    sink(stage, percent, message)


def _native_binary_ok(path):
    try:
        with open(path, "rb") as fh:
            head = fh.read(4)
    except OSError:
        return False
    if os.name == "nt":
        return head[:2] == b"MZ"
    return head[:4] == b"\x7fELF"


def find_ffmpeg(config):
    candidates = []
    configured = config.get("ffmpeg_path")
    if configured and str(configured).strip():
        path = to_native_path(configured)
        if path.is_file():
            candidates.append(path)
    if BUNDLED_FFMPEG.is_file():
        candidates.append(BUNDLED_FFMPEG)
    which = shutil.which("ffmpeg")
    if which:
        candidates.append(Path(which))
    for candidate in candidates:
        if os.access(candidate, os.X_OK) and _native_binary_ok(candidate):
            return candidate
    raise HelperError(
        "ffmpeg が見つかりません。config.json の ffmpeg_path を指定するか "
        f"{BUNDLED_FFMPEG} を配置してください"
    )


def ydl_base_opts(ffmpeg_path, outtmpl=None):
    opts = {
        "format": "bestaudio[ext=m4a]/bestaudio/best",
        "noplaylist": True,
        "quiet": True,
        "no_warnings": True,
        "noprogress": True,
        "socket_timeout": 30,
        "retries": 3,
        "ffmpeg_location": str(ffmpeg_path),
        "logger": _SilentLogger(),
    }
    if outtmpl:
        opts["outtmpl"] = {"default": outtmpl}
    return opts


def _clean_dl_error(exc):
    """yt-dlpのエラー文から報告誘導などのノイズを取り除き、ユーザーに必要な部分だけを残す"""
    message = str(exc).strip()
    for marker in ("; please report this issue", "(caused by"):
        index = message.find(marker)
        if index > 0:
            message = message[:index].strip()
    return message


def fetch_info(url, ffmpeg_path):
    emit("info", 5, "動画情報を取得中")
    try:
        with yt_dlp.YoutubeDL(ydl_base_opts(ffmpeg_path)) as ydl:
            info = ydl.extract_info(url, download=False)
    except yt_dlp.utils.DownloadError as exc:
        raise HelperError(f"動画情報の取得に失敗しました: {_clean_dl_error(exc)}")
    except Exception as exc:
        raise HelperError(f"動画情報の取得に失敗しました: {exc}")
    if not info:
        raise HelperError("動画情報を取得できませんでした")
    if info.get("_type") in ("playlist", "multi_video"):
        raise HelperError("プレイリストURLのようです。動画単位のURLを指定してください")
    if info.get("is_live"):
        raise HelperError("ライブ配信のため処理できません")
    video_id = str(info.get("id") or "")
    if not VIDEO_ID_RE.match(video_id):
        raise HelperError(f"YouTube動画IDとして不正です: {video_id}")
    title = str(info.get("title") or "").strip()
    if not title:
        raise HelperError("動画タイトルを取得できませんでした")
    duration = to_int(info.get("duration"))
    if duration is None or duration < 1:
        raise HelperError("動画の長さを取得できませんでした")
    channel = (
        str(info.get("channel") or info.get("uploader") or info.get("creator") or "").strip()
        or None
    )
    return {
        "video_id": video_id,
        "title": title,
        "channel": channel,
        "duration": duration,
    }


def clean_channel(channel):
    if not channel:
        return None
    cleaned = CHANNEL_TOPIC_RE.sub("", channel).strip()
    return cleaned or None


def _norm_text(text):
    return re.sub(r"\s+", "", str(text)).casefold()


def strip_bracket_noise(title):
    def repl(match):
        return "" if NOISE_WORDS_RE.search(match.group(0)) else match.group(0)

    cleaned = BRACKET_RE.sub(repl, title)
    return re.sub(r"\s{2,}", " ", cleaned).strip()


def split_artist_title(title, artist_guess):
    if not artist_guess:
        return title
    for sep in (" - ", " − ", " – ", " — "):
        if sep in title:
            left, right = title.split(sep, 1)
            if not _norm_text(left) or not _norm_text(right):
                continue
            if (
                _norm_text(left) == _norm_text(artist_guess)
                or _norm_text(left) in _norm_text(artist_guess)
                or _norm_text(artist_guess) in _norm_text(left)
            ):
                return right.strip()
    return title


def first_artist_name(credit):
    if not isinstance(credit, list):
        return None
    for entry in credit:
        if isinstance(entry, dict):
            name = entry.get("name")
            if name:
                return str(name)
            artist = entry.get("artist")
            if isinstance(artist, dict) and artist.get("name"):
                return str(artist["name"])
    return None


def pick_release(release_list):
    entries = [r for r in (release_list or []) if isinstance(r, dict) and r.get("id")]
    if not entries:
        return None

    def sort_key(entry):
        official = 0 if str(entry.get("status") or "").lower() == "official" else 1
        return (official, str(entry.get("date") or "9999"))

    return sorted(entries, key=sort_key)[0]


def mb_call(func, *args, **kwargs):
    for attempt in range(3):
        try:
            return func(*args, **kwargs)
        except Exception:
            if attempt == 2:
                raise
            time.sleep(2.0 * (attempt + 1))


def enrich_from_release(mb_data):
    release_id = mb_data.get("release_id")
    if not release_id:
        return mb_data
    try:
        result = mb_call(
            musicbrainzngs.get_release_by_id,
            release_id,
            includes=["artist-credits", "release-groups", "recordings"],
        )
        release = result.get("release") or {}
        if release.get("title"):
            mb_data["album"] = str(release["title"])
        album_artist = first_artist_name(release.get("artist-credit"))
        if album_artist:
            mb_data["album_artist"] = album_artist
        year = to_int(str(release.get("date") or "")[:4])
        if year and 1900 <= year <= 2100:
            mb_data["year"] = year
        group = release.get("release-group") or {}
        if group.get("id"):
            mb_data["release_group_id"] = str(group["id"])
        recording_id = mb_data.get("recording_id")
        for medium in release.get("medium-list") or []:
            for track in medium.get("track-list") or []:
                recording = track.get("recording") or {}
                if recording_id and recording.get("id") == recording_id:
                    position = to_int(track.get("position"))
                    if position and 1 <= position <= 999:
                        mb_data["track_number"] = position
                    break
            if mb_data.get("track_number"):
                break
    except Exception:
        pass
    return mb_data


def _norm_key(text):
    return re.sub(r"[^\w]+", "", str(text or "").casefold(), flags=re.UNICODE)


def _lcs_len(a, b):
    if not a or not b:
        return 0
    prev = [0] * (len(b) + 1)
    for i in range(1, len(a) + 1):
        cur = [0] * (len(b) + 1)
        for j in range(1, len(b) + 1):
            if a[i - 1] == b[j - 1]:
                cur[j] = prev[j - 1] + 1
            else:
                cur[j] = max(prev[j], cur[j - 1])
        prev = cur
    return prev[-1]


def title_pass(query_title, mb_title):
    a, b = _norm_key(query_title), _norm_key(mb_title)
    if not a or not b:
        return False
    if a == b or a in b or b in a:
        return True
    return _lcs_len(a, b) / min(len(a), len(b)) >= 0.5


def artist_pass(guess, mb_artist):
    if not guess or not mb_artist:
        return True
    g, m = _norm_key(guess), _norm_key(mb_artist)
    return g == m or g in m or m in g


def musicbrainz_match(raw_title, channel, duration_sec):
    musicbrainzngs.set_useragent(
        f"{APP_NAME}-PC-Helper", HELPER_VERSION, MB_CONTACT_URL
    )
    try:
        musicbrainzngs.set_rate_limit(1.0)
    except Exception:
        pass
    artist_guess = clean_channel(channel)
    query_title = split_artist_title(strip_bracket_noise(raw_title), artist_guess)
    if not query_title:
        query_title = raw_title
    kwargs = {"recording": query_title, "limit": 25}
    if artist_guess:
        kwargs["artist"] = artist_guess
    try:
        result = mb_call(musicbrainzngs.search_recordings, **kwargs)
    except Exception:
        return None
    recordings = (result or {}).get("recording-list") or []
    candidates = []
    for rec in recordings:
        if not title_pass(query_title, rec.get("title")):
            continue
        if not artist_pass(artist_guess, first_artist_name(rec.get("artist-credit"))):
            continue
        length_ms = to_int(rec.get("length"))
        if length_ms is None or length_ms <= 0:
            continue
        diff = abs(length_ms / 1000.0 - duration_sec)
        if diff <= MB_DURATION_TOLERANCE_SEC:
            score = to_int(rec.get("score")) or 0
            candidates.append((diff, -score, rec))
    if not candidates:
        return None
    candidates.sort(key=lambda item: (item[0], item[1]))
    rec = candidates[0][2]
    mb_data = {
        "recording_id": str(rec.get("id")) if rec.get("id") else None,
        "title": str(rec.get("title") or raw_title),
        "artist": first_artist_name(rec.get("artist-credit")),
        "album": None,
        "album_artist": None,
        "track_number": None,
        "year": None,
        "release_id": None,
        "release_group_id": None,
    }
    release = pick_release(rec.get("release-list"))
    if release:
        mb_data["release_id"] = str(release.get("id"))
        mb_data["album"] = str(release.get("title")) if release.get("title") else None
        group = release.get("release-group") or {}
        if group.get("id"):
            mb_data["release_group_id"] = str(group["id"])
        year = to_int(str(release.get("date") or "")[:4])
        if year and 1900 <= year <= 2100:
            mb_data["year"] = year
    return enrich_from_release(mb_data)


def fetch_yt_thumbnail(video_id):
    for name in ("maxresdefault", "sddefault", "hqdefault", "mqdefault", "default"):
        url = f"https://i.ytimg.com/vi/{video_id}/{name}.jpg"
        try:
            response = requests.get(url, timeout=30)
        except requests.RequestException:
            continue
        if response.status_code == 200 and len(response.content) > 2000:
            return response.content, url
    return None, None


def fetch_coverart_archive(url):
    try:
        response = requests.get(url, timeout=30, allow_redirects=True)
    except requests.RequestException:
        return None
    content_type = str(response.headers.get("Content-Type") or "")
    if response.status_code == 200 and content_type.startswith("image/") and len(response.content) > 2000:
        return response.content
    return None


def fetch_cover(mb_data, video_id):
    yt_bytes, yt_url = fetch_yt_thumbnail(video_id)
    if yt_url is None:
        raise HelperError("YouTubeサムネイルを取得できませんでした")
    caa_urls = []
    if mb_data and mb_data.get("release_id"):
        release_id = mb_data["release_id"]
        caa_urls.append(
            f"https://coverartarchive.org/release/{release_id}/front-500"
        )
        caa_urls.append(
            f"https://coverartarchive.org/release/{release_id}/front"
        )
        group_id = mb_data.get("release_group_id")
        if group_id:
            caa_urls.append(
                f"https://coverartarchive.org/release-group/{group_id}/front-500"
            )
            caa_urls.append(
                f"https://coverartarchive.org/release-group/{group_id}/front"
            )
    for url in caa_urls:
        image = fetch_coverart_archive(url)
        if image is not None:
            return image, yt_url, "coverartarchive"
    if yt_bytes is None:
        raise HelperError("ジャケット画像を取得できませんでした")
    return yt_bytes, yt_url, "youtube"


def download_audio(url, workdir, ffmpeg_path):
    state = {"bucket": None, "mb_bucket": None}

    def hook(data):
        status = data.get("status")
        if status == "downloading":
            total = data.get("total_bytes") or data.get("total_bytes_estimate")
            done = data.get("downloaded_bytes") or 0
            if total:
                percent = min(30 + int(55 * done / total), 85)
                bucket = percent // 10
                if bucket != state["bucket"]:
                    state["bucket"] = bucket
                    emit("download", percent, f"音声ダウンロード中: {percent}%")
            else:
                bucket = int(done) // 1048576
                if bucket != state["mb_bucket"]:
                    state["mb_bucket"] = bucket
                    emit("download", None, f"音声ダウンロード中: {done // 1048576} MiB")
        elif status == "finished":
            emit("download", 85, "音声ダウンロード完了")

    opts = ydl_base_opts(ffmpeg_path, outtmpl=str(workdir / "source.%(ext)s"))
    opts["progress_hooks"] = [hook]
    try:
        with yt_dlp.YoutubeDL(opts) as ydl:
            retcode = ydl.download([url])
    except yt_dlp.utils.DownloadError as exc:
        raise HelperError(f"音声のダウンロードに失敗しました: {_clean_dl_error(exc)}")
    if retcode != 0:
        raise HelperError("音声のダウンロードに失敗しました")
    files = [
        p
        for p in workdir.glob("source.*")
        if p.is_file() and p.suffix not in (".part", ".ytdl")
    ]
    if not files:
        raise HelperError("音声ファイルがダウンロードされませんでした")
    return files[0]


def convert_audio(ffmpeg_path, src, dst, tags):
    cmd = [
        str(ffmpeg_path), "-hide_banner", "-loglevel", "error", "-y",
        "-i", str(src), "-vn", "-map_metadata", "-1",
    ]
    if src.suffix.lower() == ".m4a":
        cmd += ["-c:a", "copy"]
    else:
        cmd += ["-c:a", "aac", "-b:a", "192k"]
    for key in ("title", "artist", "album", "album_artist", "track", "date"):
        value = tags.get(key)
        if value:
            cmd += ["-metadata", f"{key}={value}"]
    cmd += ["-movflags", "+faststart", "-f", "mp4", str(dst)]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=600)
    except subprocess.TimeoutExpired:
        raise HelperError("ffmpeg での変換がタイムアウトしました")
    if proc.returncode != 0:
        detail = (proc.stderr or "").strip().splitlines()
        tail = detail[-1] if detail else f"exit code {proc.returncode}"
        raise HelperError(f"ffmpeg でのAAC変換に失敗しました: {tail}")
    if not dst.is_file() or dst.stat().st_size == 0:
        raise HelperError("変換後の音声ファイルが生成されませんでした")


def build_track_data(video_id, info, mb_data, yt_thumb_url, added_by, now):
    if mb_data:
        title = mb_data.get("title") or info["title"]
        artist = mb_data.get("artist")
        album = mb_data.get("album")
        album_artist = mb_data.get("album_artist")
        track_number = mb_data.get("track_number")
        year = mb_data.get("year")
        musicbrainz = {
            "recording_id": mb_data.get("recording_id"),
            "release_id": mb_data.get("release_id"),
        }
        metadata_source = "musicbrainz"
    else:
        title = info["title"]
        artist = clean_channel(info["channel"])
        album = None
        album_artist = None
        track_number = None
        year = None
        musicbrainz = None
        metadata_source = "youtube"
    if not title or not title.strip():
        raise HelperError("曲名が空です")
    if track_number is not None and not 1 <= track_number <= 999:
        track_number = None
    if year is not None and not 1900 <= year <= 2100:
        year = None
    data = {
        "video_id": video_id,
        "title": title,
        "artist": artist,
        "album": album,
        "album_artist": album_artist,
        "track_number": track_number,
        "year": year,
        "genre": None,
        "duration_sec": info["duration"],
        "source_url": f"https://www.youtube.com/watch?v={video_id}",
        "thumbnail_url": yt_thumb_url,
        "audio_file": f"audio/{video_id}.m4a",
        "musicbrainz": musicbrainz,
        "metadata_source": metadata_source,
        "added_by": added_by,
        "added_at": now,
        "updated_at": now,
        "status": "ready",
        "error": None,
    }
    return data


def merge_track_data(new_data, existing):
    if not isinstance(existing, dict):
        return new_data
    merged = {}
    for key in TRACK_KEYS:
        if key in ("added_by", "added_at"):
            merged[key] = existing.get(key) or new_data[key]
        elif key in ("updated_at", "status", "error"):
            merged[key] = new_data[key]
        else:
            prev = existing.get(key)
            merged[key] = prev if prev is not None else new_data[key]
    for key, value in existing.items():
        if key not in merged:
            merged[key] = value
    return merged


def load_existing_track(path):
    if not path.exists():
        return None
    try:
        existing = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise HelperError(
            f"{path.name} が読み取れないため処理を中止します。手動で確認してください: {exc}"
        )
    if not isinstance(existing, dict):
        raise HelperError(f"{path.name} の形式が不正なため処理を中止します")
    return existing


WORKDIR_PREFIX = "appname-pc-helper-"
WORKDIR_STALE_SEC = 3600


def sweep_stale_workdirs():
    """クラッシュ等で残存した一時作業ディレクトリを掃除する（1時間以上経過したもののみ）"""
    import glob as _glob

    now = time.time()
    for pattern in (f"/tmp/{WORKDIR_PREFIX}*", f"{tempfile.gettempdir()}/{WORKDIR_PREFIX}*"):
        for name in set(_glob.glob(pattern)):
            path = Path(name)
            try:
                if not path.is_dir() or now - path.stat().st_mtime < WORKDIR_STALE_SEC:
                    continue
                shutil.rmtree(path, ignore_errors=True)
            except OSError:
                pass


def install_sigterm_handler():
    """SIGTERM/SIGINT時にfinally片付け（一時作業ディレクトリ削除）が走るよう例外へ変換する"""
    def handler(signum, frame):
        raise KeyboardInterrupt()

    for signame in ("SIGTERM", "SIGHUP"):
        signum = getattr(signal, signame, None)
        if signum is not None:
            try:
                signal.signal(signum, handler)
            except (ValueError, OSError):
                pass


def process(url, config, added_by=None):
    sync_dir = to_native_path(config["sync_folder"])
    if not sync_dir.is_dir():
        raise HelperError(f"同期フォルダが見つかりません: {config['sync_folder']}")
    ffmpeg_path = find_ffmpeg(config)
    added_by = added_by or config["device_name"]
    tracks_dir = sync_dir / "tracks"
    audio_dir = sync_dir / "audio"
    thumbs_dir = sync_dir / "thumbs"
    workdir = Path(tempfile.mkdtemp(prefix=WORKDIR_PREFIX))
    try:
        emit("start", 0, f"処理開始: {url}")
        info = fetch_info(url, ffmpeg_path)
        video_id = info["video_id"]
        track_path = tracks_dir / f"{video_id}.json"
        audio_path = audio_dir / f"{video_id}.m4a"
        existing = load_existing_track(track_path)
        if (
            existing
            and existing.get("status") == "ready"
            and audio_path.is_file()
        ):
            emit(
                "duplicate",
                100,
                f"既にあります: tracks/{video_id}.json のためダウンロードをスキップしました",
            )
            return video_id
        emit(
            "info",
            10,
            f"動画: {info['title']}（{info['channel'] or 'チャンネル不明'} / {info['duration']}秒）",
        )
        emit("musicbrainz", 20, "MusicBrainz照合中")
        mb_data = musicbrainz_match(info["title"], info["channel"], info["duration"])
        if mb_data:
            emit(
                "musicbrainz",
                25,
                f"照合成功: {mb_data.get('title') or ''} / {mb_data.get('artist') or ''}",
            )
        else:
            emit(
                "musicbrainz",
                25,
                "照合できなかったため YouTube の情報をそのまま採用します",
            )
        cover_bytes, yt_thumb_url, cover_source = fetch_cover(mb_data, video_id)
        emit("coverart", 30, f"ジャケット取得: {cover_source}")
        source_file = download_audio(url, workdir, ffmpeg_path)
        emit("convert", 88, "AAC変換・メタデータ埋め込み")
        now = iso_now()
        track_data = build_track_data(
            video_id, info, mb_data, yt_thumb_url, added_by, now
        )
        converted = workdir / f"{video_id}.m4a"
        convert_audio(
            ffmpeg_path,
            source_file,
            converted,
            {
                "title": track_data["title"],
                "artist": track_data["artist"],
                "album": track_data["album"],
                "album_artist": track_data["album_artist"],
                "track": str(track_data["track_number"]) if track_data["track_number"] else None,
                "date": str(track_data["year"]) if track_data["year"] else None,
            },
        )
        for directory in (tracks_dir, audio_dir, thumbs_dir):
            directory.mkdir(parents=True, exist_ok=True)
        emit("write", 92, "同期フォルダへ書き込み中")
        try:
            atomic_copy(audio_path, converted)
            atomic_write_bytes(thumbs_dir / f"{video_id}.jpg", cover_bytes)
            merged = merge_track_data(track_data, existing)
            atomic_write_bytes(track_path, serialize_json(merged))
        except OSError as exc:
            raise HelperError(
                "同期フォルダへの書き込みに失敗しました（書き込み権限・"
                f"ストレージ残容量を確認してください）: {exc}"
            )
        if not audio_path.is_file() or audio_path.stat().st_size == 0:
            raise HelperError("audio ファイルの書き込みを確認できませんでした")
        if not (thumbs_dir / f"{video_id}.jpg").is_file():
            raise HelperError("thumbs ファイルの書き込みを確認できませんでした")
        emit(
            "done",
            100,
            f"完了: {merged['title']} / {merged['artist'] or 'アーティスト不明'}",
        )
        return video_id
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


def extract_video_id(url):
    match = VIDEO_URL_RE.search(str(url or ""))
    return match.group(1) if match else None


def enqueue(url, config):
    sync_dir = to_native_path(config["sync_folder"])
    if not sync_dir.is_dir():
        raise HelperError(f"同期フォルダが見つかりません: {config['sync_folder']}")
    device_id = str(config.get("device_id") or "").strip()
    if not device_id:
        raise HelperError(
            "config.json の device_id が未設定です。request_id 生成に必要なため設定してください"
        )
    video_id = extract_video_id(url)
    if not video_id:
        raise HelperError(
            "YouTube の動画URL（watch?v=… / youtu.be/… / shorts/…）を指定してください"
        )
    source_url = f"https://www.youtube.com/watch?v={video_id}"
    queue_dir = sync_dir / "queue"
    if queue_dir.is_dir():
        for path in sorted(queue_dir.glob("*.json")):
            if path.name.startswith("_"):
                continue
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                continue
            if not isinstance(data, dict):
                continue
            if data.get("status") not in ("requested", "processing"):
                continue
            if (
                data.get("source_url") == source_url
                or data.get("target_id") == video_id
            ):
                return str(data.get("request_id") or path.stem), True
    request_id = generate_request_id(queue_dir, device_id)
    data = {key: None for key in QUEUE_KEYS}
    data.update(
        {
            "request_id": request_id,
            "type": "track",
            "source_url": source_url,
            "target_id": video_id,
            "requested_by": config["device_name"],
            "requested_at": iso_now(),
            "status": "requested",
            "error": None,
            "retry_count": 0,
        }
    )
    queue_dir.mkdir(parents=True, exist_ok=True)
    atomic_write_bytes(queue_dir / f"{request_id}.json", serialize_json(data))
    return request_id, False


def nm_send(stream, obj):
    payload = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    if len(payload) > NM_MAX_MESSAGE_BYTES:
        payload = json.dumps(
            {"type": "error", "message": "メッセージが大きすぎます"},
            ensure_ascii=False,
        ).encode("utf-8")
    stream.write(struct.pack("<I", len(payload)))
    stream.write(payload)
    stream.flush()


def nm_read_message(stream):
    header = stream.read(4)
    if not header or len(header) < 4:
        return None
    (length,) = struct.unpack("<I", header)
    if length > NM_MAX_MESSAGE_BYTES:
        raise HelperError(f"受信メッセージが大きすぎます: {length} バイト")
    if length == 0:
        return {}
    payload = stream.read(length)
    if len(payload) < length:
        return None
    try:
        return json.loads(payload.decode("utf-8"))
    except (UnicodeDecodeError, ValueError):
        raise HelperError("受信メッセージのJSON解析に失敗しました")


def nm_handle_download(msg, out, config):
    url = str(msg.get("url") or "").strip()
    if not url:
        nm_send(out, {"type": "error", "message": "url が指定されていません"})
        return

    def sink(stage, percent, message):
        nm_send(
            out,
            {"type": "progress", "stage": stage, "percent": percent, "message": message},
        )

    original_stdout = sys.stdout
    sys.stdout = sys.stderr
    set_emit_sink(sink)
    try:
        video_id = process(url, config)
        nm_send(out, {"type": "done", "video_id": video_id})
    except AppError as exc:
        nm_send(out, {"type": "error", "message": str(exc)})
    except Exception as exc:
        nm_send(out, {"type": "error", "message": f"予期しないエラー: {exc}"})
    finally:
        set_emit_sink(None)
        sys.stdout = original_stdout


def nm_handle_enqueue(msg, out, config):
    try:
        url = str(msg.get("url") or "").strip()
        if not url:
            raise HelperError("url が指定されていません")
        request_id, duplicate = enqueue(url, config)
        nm_send(
            out,
            {
                "type": "duplicate" if duplicate else "queued",
                "request_id": request_id,
            },
        )
    except AppError as exc:
        nm_send(out, {"type": "error", "message": str(exc)})


def native_messaging_main():
    stdin = sys.stdin.buffer
    out = sys.stdout.buffer
    while True:
        try:
            msg = nm_read_message(stdin)
        except HelperError as exc:
            try:
                nm_send(out, {"type": "error", "message": str(exc)})
            except OSError:
                pass
            return 1
        if msg is None:
            return 0
        if not isinstance(msg, dict):
            nm_send(out, {"type": "error", "message": "メッセージはJSONオブジェクトで送ってください"})
            continue
        mtype = msg.get("type")
        if mtype == "ping":
            nm_send(out, {"type": "pong", "version": HELPER_VERSION})
            continue
        if mtype not in ("download", "enqueue"):
            nm_send(out, {"type": "error", "message": f"不明な type です: {mtype!r}"})
            continue
        try:
            config = load_config(allow_interactive=False)
        except AppError as exc:
            nm_send(out, {"type": "error", "message": f"config.json エラー: {exc}"})
            continue
        if mtype == "download":
            nm_handle_download(msg, out, config)
        else:
            nm_handle_enqueue(msg, out, config)


QUEUE_STALE_SECONDS = 10 * 60
QUEUE_RETENTION_SECONDS = 7 * 24 * 60 * 60
QUEUE_WATCH_DEFAULT_SECONDS = 5
QUEUE_RETRY_MAX = 3
QUEUE_RETRY_WAIT_SEC = 120


def _queue_log(message):
    print(f"[queue] {message}", file=sys.stderr, flush=True)


def _queue_emit(stage, percent, message):
    _queue_log(f"{stage}: {message}")


def _iter_queue_paths(sync_dir):
    queue_dir = sync_dir / "queue"
    if not queue_dir.is_dir():
        return []
    paths = []
    for path in sorted(queue_dir.glob("*.json")):
        if path.name.startswith("_") or ".sync-conflict-" in path.name:
            continue
        paths.append(path)
    return paths


def _load_queue(path):
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def _ordered_queue(data):
    ordered = {key: data.get(key) for key in QUEUE_KEYS}
    for key, value in data.items():
        if key not in ordered:
            ordered[key] = value
    return ordered


def _save_queue(path, data):
    atomic_write_bytes(path, serialize_json(_ordered_queue(data)))


def _queue_is_stale(path, data):
    if data.get("status") != "processing":
        return False
    try:
        mtime = path.stat().st_mtime
    except OSError:
        return True
    return (time.time() - mtime) >= QUEUE_STALE_SECONDS


def _claim_queue(path, data, config):
    claimed = dict(data)
    claimed["status"] = "processing"
    claimed["processed_by"] = config["device_name"]
    claimed["processed_at"] = None
    claimed["error"] = None
    _save_queue(path, claimed)
    return claimed


def _finish_queue(path, data, success, device_name, error=None):
    finished = dict(data)
    finished["status"] = "done" if success else "failed"
    finished["processed_by"] = device_name
    finished["processed_at"] = iso_now()
    finished["error"] = None if success else (error or "不明なエラー")
    try:
        retry_count = int(finished.get("retry_count") or 0)
    except (TypeError, ValueError):
        retry_count = 0
    finished["retry_count"] = retry_count if success else retry_count + 1
    _save_queue(path, finished)


def _prune_queue(sync_dir):
    now = datetime.now().astimezone()
    for path in _iter_queue_paths(sync_dir):
        data = _load_queue(path)
        if not data or data.get("status") not in ("done", "failed"):
            continue
        processed_at = data.get("processed_at")
        if not isinstance(processed_at, str):
            continue
        try:
            parsed = datetime.fromisoformat(processed_at.replace("Z", "+00:00"))
        except ValueError:
            continue
        if parsed.tzinfo is None:
            parsed = parsed.astimezone()
        if (now - parsed).total_seconds() < QUEUE_RETENTION_SECONDS:
            continue
        try:
            path.unlink()
            _queue_log(f"7日経過したキューを削除: {path.name}")
        except OSError:
            pass


def _queue_retry_due(path, data):
    """失敗済みキューの自動再試行判定: trackのみ・回数上限内・待機時間経過で再引受する"""
    if data.get("status") != "failed":
        return False
    if str(data.get("type") or "") != "track":
        return False
    try:
        retry_count = int(data.get("retry_count") or 0)
    except (TypeError, ValueError):
        retry_count = 0
    if retry_count >= QUEUE_RETRY_MAX:
        return False
    processed_at = data.get("processed_at")
    if not isinstance(processed_at, str):
        return True
    try:
        parsed = datetime.fromisoformat(processed_at.replace("Z", "+00:00"))
    except ValueError:
        return True
    if parsed.tzinfo is None:
        parsed = parsed.astimezone()
    age = (datetime.now().astimezone() - parsed).total_seconds()
    return age >= QUEUE_RETRY_WAIT_SEC


def process_queue_once(config):
    sync_dir = to_native_path(config["sync_folder"])
    if not sync_dir.is_dir():
        raise HelperError(f"同期フォルダが見つかりません: {config['sync_folder']}")
    processed = 0
    for path in _iter_queue_paths(sync_dir):
        data = _load_queue(path)
        if data is None:
            _queue_log(f"読み取れないキューを無視: {path.name}")
            continue
        status = data.get("status")
        if status == "requested":
            pass
        elif status == "processing" and _queue_is_stale(path, data):
            _queue_log(f"10分以上経過した処理を再引受: {path.name}")
        elif _queue_retry_due(path, data):
            _queue_log(f"失敗キューを自動再試行: {path.name}")
        else:
            continue
        claimed = _claim_queue(path, data, config)
        request_id = str(claimed.get("request_id") or path.stem)
        request_type = str(claimed.get("type") or "")
        source_url = str(claimed.get("source_url") or "").strip()
        requested_by = str(claimed.get("requested_by") or "").strip() or None
        _queue_log(f"引受: {request_id} ({request_type})")
        original_stdout = sys.stdout
        set_emit_sink(_queue_emit)
        sys.stdout = sys.stderr
        try:
            if request_type != "track":
                raise HelperError(
                    f"type={request_type} はフェーズ4の最小キュー監視では未対応です"
                )
            if not source_url:
                raise HelperError("source_url が空です")
            video_id = process(source_url, config, added_by=requested_by)
            _finish_queue(
                path,
                claimed,
                success=True,
                device_name=config["device_name"],
            )
            _queue_log(f"完了: {request_id} → {video_id}")
        except Exception as exc:
            _finish_queue(
                path,
                claimed,
                success=False,
                device_name=config["device_name"],
                error=str(exc),
            )
            _queue_log(f"失敗: {request_id}: {exc}")
        finally:
            set_emit_sink(None)
            sys.stdout = original_stdout
        processed += 1
    return processed


def queue_watch_main(once=False, interval=QUEUE_WATCH_DEFAULT_SECONDS):
    config = load_config(allow_interactive=False)
    sync_dir = to_native_path(config["sync_folder"])
    if not sync_dir.is_dir():
        raise HelperError(f"同期フォルダが見つかりません: {config['sync_folder']}")
    interval = max(2, int(interval))
    _queue_log(
        f"キュー監視を開始します（{config['device_name']} / {sync_dir} / {interval}秒間隔）"
    )
    try:
        while True:
            try:
                for line in sweep_conflicts(sync_dir):
                    _queue_log(line)
            except Exception as exc:
                _queue_log(f"競合コピーの処理に失敗: {exc}")
            try:
                process_queue_once(config)
            except Exception as exc:
                _queue_log(f"キューの処理に失敗: {exc}")
            try:
                _prune_queue(sync_dir)
            except Exception as exc:
                _queue_log(f"キューの整理に失敗: {exc}")
            if once:
                return 0
            time.sleep(interval)
    except KeyboardInterrupt:
        _queue_log("キュー監視を停止しました")
        return 0


YTDLP_STALE_DAYS = 90


def ytdlp_age_days():
    """yt-dlpのバージョン番号は日付（YYYY.MM.DD）のため、そこから経過日数を概算する"""
    try:
        parts = str(yt_dlp.version.__version__).split(".")
        released = datetime(int(parts[0]), int(parts[1]), int(parts[2]))
    except (ValueError, IndexError):
        return None
    return max((datetime.now() - released).days, 0)


def self_check():
    print(f"helper.py {HELPER_VERSION} / {APP_NAME} {APP_VERSION}")
    version = str(yt_dlp.version.__version__)
    age = ytdlp_age_days()
    if age is not None and age >= YTDLP_STALE_DAYS:
        print(
            f"yt-dlp {version}（リリースから約{age}日経過）"
            f"… YouTube側の仕様変更で失敗しやすくなっています。更新を推奨:",
            file=sys.stderr,
        )
        print(
            "  WSL側: ~/venvs/music-sync-app/bin/pip install -U yt-dlp",
            file=sys.stderr,
        )
    else:
        age_text = f"（リリースから約{age}日）" if age is not None else ""
        print(f"yt-dlp {version}{age_text}")
    try:
        config = load_config(allow_interactive=False)
    except AppError as exc:
        print(f"config.json: エラー: {exc}", file=sys.stderr)
        return 1
    sync_dir = to_native_path(config["sync_folder"])
    if not sync_dir.is_dir():
        print(f"同期フォルダが見つかりません: {config['sync_folder']}", file=sys.stderr)
        return 1
    try:
        ffmpeg_path = find_ffmpeg(config)
    except HelperError as exc:
        print(str(exc), file=sys.stderr)
        return 1
    print(f"同期フォルダ: {config['sync_folder']}")
    print(f"デバイス表示名: {config['device_name']}")
    print(f"ffmpeg: {ffmpeg_path}")
    print("OK: 依存・設定の確認に成功しました")
    return 0


def main():
    args = sys.argv[1:]
    sweep_stale_workdirs()
    install_sigterm_handler()
    if args and args[0] in NM_HOST_MODE_ARGS:
        return native_messaging_main()
    if args == ["--check"]:
        return self_check()
    if args and args[0] in ("--queue-watch", "--watch-queue"):
        interval = QUEUE_WATCH_DEFAULT_SECONDS
        if len(args) > 1:
            interval = to_int(args[1])
            if interval is None or interval < 2:
                print("監視間隔は2秒以上の整数で指定してください", file=sys.stderr)
                return 2
        try:
            return queue_watch_main(interval=interval)
        except HelperError as exc:
            print(f"エラー: {exc}", file=sys.stderr)
            return 1
    if args == ["--queue-once"]:
        try:
            return queue_watch_main(once=True)
        except HelperError as exc:
            print(f"エラー: {exc}", file=sys.stderr)
            return 1
    if len(args) != 1 or args[0].startswith("-"):
        print(
            "使い方: python helper.py <YouTube動画URL>", file=sys.stderr
        )
        print(
            "       python helper.py --native-messaging  (Chrome拡張との接続モード)",
            file=sys.stderr,
        )
        print("       python helper.py --check            (依存・設定の確認)", file=sys.stderr)
        print(
            "       python helper.py --queue-watch [秒] (queueを監視してDLする)",
            file=sys.stderr,
        )
        print(
            "       python helper.py --queue-once       (queueを1回だけ処理する)",
            file=sys.stderr,
        )
        return 2
    try:
        config = load_config()
        process(args[0], config)
        return 0
    except HelperError as exc:
        emit("error", None, str(exc))
        print(f"エラー: {exc}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("中断されました", file=sys.stderr)
        return 130


if __name__ == "__main__":
    sys.exit(main())
