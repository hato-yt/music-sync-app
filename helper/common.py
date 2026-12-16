import json
import os
import re
import secrets
import shutil
import sys
import time
from datetime import datetime
from pathlib import Path

APP_NAME = "AppName"
APP_VERSION = "0.3.0"
SCRIPT_DIR = Path(__file__).resolve().parent
CONFIG_PATH = SCRIPT_DIR / "config.json"
VIDEO_ID_RE = re.compile(r"^[A-Za-z0-9_-]{11}$")
WIN_PATH_RE = re.compile(r"^([A-Za-z]):[\\/](.*)$")
MANAGED_BEGIN = "// BEGIN AppName MANAGED"
MANAGED_END = "// END AppName MANAGED"
CONFLICT_RE = re.compile(r"^(.+)\.sync-conflict-\d{8}-\d{6}-[A-Z0-9]+\.json$")
MANAGED_TRAILER = "// ↓ここより下は手動追記できます（AppName はこの領域を変更しません）\n"


class AppError(Exception):
    pass


def iso_now():
    stamp = datetime.now().astimezone().isoformat(timespec="seconds")
    return stamp.replace("+00:00", "Z")


def to_int(value):
    try:
        return int(str(value).strip())
    except (TypeError, ValueError):
        return None


def to_native_path(raw):
    text = str(raw).strip().strip('"').strip("'").rstrip("\\/").strip()
    match = WIN_PATH_RE.match(text)
    if match and os.name != "nt":
        drive = match.group(1).lower()
        rest = match.group(2).replace("\\", "/")
        mount = Path("/mnt") / drive
        if mount.is_dir():
            return (mount / rest).expanduser()
    return Path(text).expanduser()


def _prompt(message):
    print(message, file=sys.stderr, flush=True)
    return input()


def interactive_setup():
    print("config.json が見つからないため、初期設定を行います。", file=sys.stderr)
    sync_raw = ""
    sync_dir = None
    for _ in range(3):
        sync_raw = _prompt("同期フォルダのパス（例: D:\\Syncthing\\music-sync）: ").strip()
        if not sync_raw:
            continue
        candidate = to_native_path(sync_raw)
        if candidate.is_dir():
            sync_dir = candidate
            break
        print(f"フォルダが見つかりません: {sync_raw}", file=sys.stderr)
    if sync_dir is None:
        raise AppError("同期フォルダの場所を確認できませんでした")
    name = ""
    while True:
        name = _prompt("この端末の表示名（added_by。Syncthingのデバイス名と同一を推奨）: ").strip()
        if name and len(name) <= 64 and name == name.strip():
            break
        print("1〜64文字・前後の空白なしで入力してください", file=sys.stderr)
    config = {
        "sync_folder": sync_raw,
        "device_id": None,
        "device_name": name,
        "ffmpeg_path": None,
    }
    CONFIG_PATH.write_text(
        json.dumps(config, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"config.json を作成しました: {CONFIG_PATH}", file=sys.stderr)
    return config


def load_config(allow_interactive=True):
    if not CONFIG_PATH.exists():
        if allow_interactive:
            return interactive_setup()
        raise AppError(
            "config.json が見つかりません。helper.py を一度実行して初期設定を完了してください"
        )
    try:
        config = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise AppError(f"config.json の読み込みに失敗しました: {exc}")
    if not isinstance(config, dict) or not str(config.get("sync_folder", "")).strip():
        raise AppError("config.json に sync_folder が設定されていません")
    name = config.get("device_name")
    if not isinstance(name, str) or not name.strip() or len(name) > 64 or name != name.strip():
        raise AppError("config.json の device_name が不正です（1〜64文字・前後の空白なし）")
    return config


def serialize_json(data):
    return (json.dumps(data, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def atomic_write_bytes(dest, data):
    tmp = dest.with_name(dest.name + ".tmp")
    try:
        tmp.write_bytes(data)
        os.replace(tmp, dest)
    except Exception:
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def atomic_copy(dest, src):
    tmp = dest.with_name(dest.name + ".tmp")
    try:
        shutil.copyfile(src, tmp)
        os.replace(tmp, dest)
    except Exception:
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def generate_request_id(queue_dir, device_id):
    prefix = str(device_id or "").strip()[:7] or "unknown"
    queue_dir.mkdir(parents=True, exist_ok=True)
    while True:
        request_id = f"{prefix}-{int(time.time() * 1000)}-{secrets.token_hex(2)}"
        if not (queue_dir / f"{request_id}.json").exists():
            return request_id


def generate_op_id(device_id, existing_op_ids):
    """op_id の生成（spec §5.4: §5.3 と同一規則・operations 内で一意）。"""
    prefix = str(device_id or "").strip()[:7] or "unknown"
    existing = set(existing_op_ids)
    for _ in range(100):
        op_id = f"{prefix}-{int(time.time() * 1000)}-{secrets.token_hex(2)}"
        if op_id not in existing:
            return op_id
    raise AppError("一意な op_id を生成できませんでした")


def state_file_path(sync_dir, device_id):
    return sync_dir / "state" / f"{device_id}.json"


def read_own_state(sync_dir, device_id):
    path = state_file_path(sync_dir, device_id)
    if not path.exists():
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        raise AppError(f"state/{path.name} が読み取れないため処理を中止します: {exc}")
    if not isinstance(data, dict):
        raise AppError(f"state/{path.name} の形式が不正なため処理を中止します")
    return data


def read_all_states(sync_dir):
    states = []
    state_dir = sync_dir / "state"
    if not state_dir.is_dir():
        return states
    for path in sorted(state_dir.glob("*.json")):
        if path.name.startswith("_"):
            continue
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if isinstance(data, dict) and data.get("device_id"):
            states.append(data)
    return states


def normalize_operations(data):
    """state JSON から操作履歴を取り出す。

    旧形式（saved_tracks: string[]）は各 video_id を saved: true の操作として
    読み替える（spec §8.5 の移行規則）。
    """
    out = []
    raw_ops = data.get("operations")
    if isinstance(raw_ops, list):
        for entry in raw_ops:
            if not isinstance(entry, dict):
                continue
            op = {
                "op_id": str(entry.get("op_id") or ""),
                "track_id": str(entry.get("track_id") or ""),
                "saved": entry.get("saved") is True,
                "updated_at": str(entry.get("updated_at") or ""),
            }
            if op["op_id"] and VIDEO_ID_RE.match(op["track_id"]) and op["updated_at"]:
                out.append(op)
    if not out:
        raw_saved = data.get("saved_tracks")
        if isinstance(raw_saved, list):
            fallback = str(data.get("updated_at") or "") or "1970-01-01T00:00:00Z"
            for index, vid in enumerate(raw_saved):
                if isinstance(vid, str) and VIDEO_ID_RE.match(vid):
                    out.append(
                        {
                            "op_id": f"legacy-{index}-{vid}",
                            "track_id": vid,
                            "saved": True,
                            "updated_at": fallback,
                        }
                    )
    return out


def _op_newer(a, b):
    if a["updated_at"] != b["updated_at"]:
        return a["updated_at"] > b["updated_at"]
    return a["op_id"] >= b["op_id"]


def shared_saved_state(sync_dir):
    """曲ごとに全端末の最新操作を集め、{video_id: saved} を返す（spec §4.3/§8.1）。"""
    latest = {}
    for state in read_all_states(sync_dir):
        for op in normalize_operations(state):
            current = latest.get(op["track_id"])
            if current is None or _op_newer(op, current):
                latest[op["track_id"]] = op
    return {vid: op["saved"] for vid, op in latest.items()}


def write_own_state(sync_dir, device_id, device_name, operations):
    data = {
        "device_id": device_id,
        "device_name": device_name,
        "operations": operations,
        "app": APP_NAME,
        "app_version": APP_VERSION,
        "updated_at": iso_now(),
    }
    state_dir = sync_dir / "state"
    state_dir.mkdir(parents=True, exist_ok=True)
    atomic_write_bytes(state_file_path(sync_dir, device_id), serialize_json(data))


def append_operation(sync_dir, device_id, device_name, track_id, saved):
    """自分の state へ保存・取消の操作を追記する（spec §8.2/§8.4）。

    旧形式のファイルだった場合は operations 形式へ移行して書き込む。
    音声の取得・削除は行わない（アプリ層の責務）。
    """
    if not VIDEO_ID_RE.match(str(track_id or "")):
        raise AppError(f"video_id が不正です: {track_id}")
    existing = read_own_state(sync_dir, device_id)
    operations = normalize_operations(existing) if existing else []
    op = {
        "op_id": generate_op_id(device_id, {op["op_id"] for op in operations}),
        "track_id": track_id,
        "saved": bool(saved),
        "updated_at": iso_now(),
    }
    operations.append(op)
    write_own_state(sync_dir, device_id, device_name, operations)
    return op


def regenerate_stignore(sync_dir, fetch_ids, is_keeper=False):
    """.stignore の管理ブロックを全再生成する（spec §9.2）。

    - PC（保管役）: `(?d)*.tmp` のみ（音声は既定除外しない）
    - Android: 取得対象の例外行 → `(?d)*.tmp` → `/audio/**`
    """
    if is_keeper:
        lines = ["(?d)*.tmp"]
    else:
        lines = [f"!/audio/{vid}.m4a" for vid in sorted(set(fetch_ids))]
        lines += ["(?d)*.tmp", "/audio/**"]
    block = MANAGED_BEGIN + "\n" + "\n".join(lines) + "\n" + MANAGED_END
    path = sync_dir / ".stignore"
    if path.exists():
        text = path.read_text(encoding="utf-8")
        if MANAGED_BEGIN in text and MANAGED_END in text:
            pre, rest = text.split(MANAGED_BEGIN, 1)
            _, post = rest.split(MANAGED_END, 1)
            new_text = pre + block + post
        else:
            new_text = block + "\n" + "\n" + text
    else:
        new_text = block + "\n" + MANAGED_TRAILER
    atomic_write_bytes(path, new_text.encode("utf-8"))


def _conflict_element_count(data):
    for key in ("track_ids", "operations", "saved_tracks"):
        value = data.get(key)
        if isinstance(value, list):
            return len(value)
    return len(data) if isinstance(data, dict) else 0


def _conflict_writer_name(data):
    for key in ("updated_by", "added_by", "created_by", "requested_by"):
        value = data.get(key)
        if isinstance(value, str) and value:
            return value
    return ""


def pick_conflict_winner(current, other, subdir):
    key = "processed_at" if subdir == "queue" else "updated_at"
    ta, tb = str(current.get(key) or ""), str(other.get(key) or "")
    if ta != tb:
        return current if ta > tb else other
    done_states = ("ready", "done")
    ra = str(current.get("status") or "") in done_states
    rb = str(other.get("status") or "") in done_states
    if ra != rb:
        return current if ra else other
    na, nb = _conflict_element_count(current), _conflict_element_count(other)
    if na != nb:
        return current if na > nb else other
    wa, wb = _conflict_writer_name(current), _conflict_writer_name(other)
    if wa != wb:
        return current if wa > wb else other
    return current


def sweep_conflicts(sync_dir):
    log = []
    for subdir in ("tracks", "playlists", "queue"):
        directory = sync_dir / subdir
        if not directory.is_dir():
            continue
        for path in sorted(directory.glob("*.sync-conflict-*.json")):
            match = CONFLICT_RE.match(path.name)
            if not match:
                continue
            canonical = directory / f"{match.group(1)}.json"

            def load(target):
                try:
                    return json.loads(target.read_text(encoding="utf-8"))
                except (OSError, ValueError):
                    return None

            other = load(path)
            if other is None or not isinstance(other, dict):
                path.unlink(missing_ok=True)
                log.append(f"読み取れない競合コピーを削除: {path.name}")
                continue
            current = load(canonical) if canonical.exists() else None
            if current is None or not isinstance(current, dict):
                atomic_write_bytes(canonical, serialize_json(other))
                path.unlink(missing_ok=True)
                log.append(f"正規ファイルが無いため競合コピーを採用: {path.name} → {canonical.name}")
                continue
            winner = pick_conflict_winner(current, other, subdir)
            if winner is other:
                atomic_write_bytes(canonical, serialize_json(other))
                log.append(f"競合コピーを正として採用（新しい方）: {path.name} → {canonical.name}")
            else:
                log.append(f"競合コピーを削除（正規ファイルが新しい）: {path.name}")
            path.unlink(missing_ok=True)
    return log
