"""Storage shared by the installed app, its launchers and previous AI Route versions."""
from pathlib import Path
import fcntl
import os
import stat
import tempfile

HOME = Path(os.environ.get("AI_ROUTE_HOME", Path.home())).absolute()


def support(home):
    return home / "Library/Application Support/Rex Projects"


def config(home):
    return support(home) / "Route"


def local_endpoints():
    """Optional per-user LAN endpoints. Never read from a checkout or app bundle."""
    path = config(HOME) / "local-endpoints.json"
    try:
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            return {}
        import json
        data = json.loads(path.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def state(home):
    return support(home) / "RouteState"


def cache(home):
    return home / "Library/Caches/Rex Projects"


def _private(path):
    path.mkdir(parents=True, exist_ok=True, mode=0o700)
    st = path.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid():
        raise ValueError(f"数据目录归属或类型异常，未修改 {path}")
    if stat.S_IMODE(st.st_mode) != 0o700:
        path.chmod(0o700)


def _linked(path, target):
    return path.is_symlink() and os.readlink(path) == str(target)


def _plan(old, new, *, disposable=False):
    # A self-link can only be left between symlink() and RENAME_SWAP.
    if _linked(new, new) and old.is_dir() and not old.is_symlink():
        new.unlink()
    if new.is_symlink() or (new.exists() and not new.is_dir()):
        raise ValueError(f"目标不是普通目录，未覆盖 {new}")
    if old.is_symlink():
        if not _linked(old, new) or (not disposable and not new.is_dir()):
            raise ValueError(f"请检查旧数据链接 {old}")
        return False
    if not old.exists():
        return False
    if not old.is_dir() or old.stat().st_uid != os.getuid():
        raise ValueError(f"旧目录归属或类型异常，未修改 {old}")
    if new.exists():
        raise ValueError(f"新旧数据目录同时存在，未覆盖 {old} 或 {new}")
    return True


def _swap(old, new):
    # macOS swaps the directory and link in one operation. Existing SQLite
    # connections keep their inodes and older clients never see a missing policy.
    import ctypes
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    new.symlink_to(new, target_is_directory=True)
    if rename(os.fsencode(old), os.fsencode(new), 0x00000002) != 0:  # RENAME_SWAP
        code = ctypes.get_errno()
        new.unlink()
        raise OSError(code, os.strerror(code), str(old))
    _private(new)


def _backup(base, sources):
    from contextlib import closing
    import shutil
    import sqlite3
    folder = base / "Backups"
    _private(folder)
    dest = Path(tempfile.mkdtemp(prefix="pre-migration-", dir=folder))

    def copy_file(src, dst):
        if str(src).endswith(".sqlite"):
            with closing(sqlite3.connect(Path(src).as_uri() + "?mode=ro", uri=True)) as reader, \
                    closing(sqlite3.connect(dst)) as writer:
                reader.backup(writer)
            os.chmod(dst, 0o600)
        else:
            shutil.copy2(src, dst)

    for source, name in sources:
        shutil.copytree(source, dest / name, symlinks=True, copy_function=copy_file,
                        ignore=shutil.ignore_patterns("*.sqlite-wal", "*.sqlite-shm", "*.sqlite-journal"))
    return dest


def prepare(home=HOME):
    """Run before any CLI action, including guard ticks and direct shell launches."""
    home = home.absolute()
    base = support(home)
    _private(base)
    old_config, old_state = home / ".config/ai-route", home / ".cache/ai-route"
    route, data, quotas = config(home), state(home), cache(home) / "claude"
    # The GUI, its guard and terminal shortcuts may start at the same time.
    lock = os.open(base / ".storage.lock", os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        migrate_config = _plan(old_config, route)
        migrate_state = _plan(old_state, data)
        src_quota = (old_state if migrate_state else data) / "claude"
        _private(quotas.parent)
        migrate_quota = _plan(src_quota, quotas, disposable=True)
        sources = []
        if migrate_config:
            sources.append((old_config, "Route"))
        if migrate_state:
            sources.append((old_state, "RouteState"))
        backup = _backup(base, sources) if sources else None
        for old, new, move in ((old_config, route, migrate_config), (old_state, data, migrate_state),
                               (data / "claude", quotas, migrate_quota)):
            if move:
                _swap(old, new)
            else:
                _private(new)
        # On upgrades preserve both entry points, even if one had no data yet.
        # Clean installs use only Library and do not need dot directories.
        if old_config.is_symlink() or old_state.is_symlink():
            for old, new in ((old_config, route), (old_state, data), (data / "claude", quotas)):
                if not old.is_symlink():
                    old.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                    old.symlink_to(new, target_is_directory=True)
        return backup
    finally:
        os.close(lock)
