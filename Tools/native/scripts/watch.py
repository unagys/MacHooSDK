#!/usr/bin/env python3
"""Event-driven macOS kqueue watcher for standalone Swift packages.

Contract:
    python3 scripts/watch.py --source <abs-source> --launch-file <abs-managed-path> -- <prepare-argv...>

Runs `<prepare-argv...>` verbatim (no shell) on startup and after debounced edits to
`playground.json`, `Package.swift`, `Sources` directories, and Swift inputs. Removes any stale
`--launch-file` before each prepare run, reads the fresh JSON argv array on success, and manages
one supervised host process with `stdin=PIPE` using `select.kqueue` with zero idle polling.
"""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import errno
import hashlib
import json
import os
from pathlib import Path
import select
import signal
import stat
import subprocess
import sys
import time
from typing import Dict, List, Optional, Sequence, Set, Tuple


MACOS_OS_ROOT_SYMLINKS = {Path("/tmp"), Path("/var"), Path("/etc")}
O_EVTONLY = getattr(os, "O_EVTONLY", 0x8000 if sys.platform == "darwin" else os.O_RDONLY)
O_CLOEXEC = getattr(os, "O_CLOEXEC", 0)
O_NOFOLLOW = getattr(os, "O_NOFOLLOW", 0)

VNODE_FLAGS = (
    select.KQ_NOTE_WRITE
    | select.KQ_NOTE_DELETE
    | select.KQ_NOTE_EXTEND
    | select.KQ_NOTE_ATTRIB
    | select.KQ_NOTE_RENAME
    | select.KQ_NOTE_REVOKE
)

MAX_LAUNCH_FILE_BYTES = 262_144
MAX_POINTER_FILE_BYTES = 65_536
MAX_HASH_FILE_BYTES = 4 * 1024 * 1024
ROOT_MANIFEST_NAMES = ("playground.json", "Package.swift")


class SourceUnavailableError(RuntimeError):
    """Raised when the watched extension source root disappears or becomes a symlink."""


def log_info(message: str) -> None:
    sys.stderr.write(f"[watch] {message}\n")
    sys.stderr.flush()


def has_disallowed_symlink(path: Path) -> bool:
    cur = Path(os.path.abspath(str(path)))
    while True:
        if os.path.islink(str(cur)) and cur not in MACOS_OS_ROOT_SYMLINKS:
            return True
        if cur.parent == cur:
            return False
        cur = cur.parent


def validate_absolute_source(raw: str) -> Path:
    if not os.path.isabs(raw):
        raise ValueError(f"--source must be an absolute path: {raw!r}")
    abs_path = Path(os.path.abspath(raw))
    if has_disallowed_symlink(abs_path):
        raise ValueError(f"Refusing symlink in --source path: {raw!r}")
    try:
        st = os.lstat(str(abs_path))
    except OSError as exc:
        raise ValueError(f"--source does not exist: {abs_path}") from exc
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
        raise ValueError(f"--source must be a real directory: {abs_path}")
    return Path(os.path.realpath(str(abs_path)))


def validate_absolute_launch_file(raw: str) -> Path:
    if not os.path.isabs(raw):
        raise ValueError(f"--launch-file must be an absolute path: {raw!r}")
    abs_path = Path(os.path.abspath(raw))
    if has_disallowed_symlink(abs_path):
        raise ValueError(f"Refusing symlink in --launch-file path: {raw!r}")
    if os.path.lexists(str(abs_path)):
        st = os.lstat(str(abs_path))
        if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
            raise ValueError(f"--launch-file must be a regular file, not symlink/directory: {abs_path}")
    return abs_path


def remove_stale_launch_file(path: Path) -> None:
    if has_disallowed_symlink(path):
        raise RuntimeError(f"Refusing symlink in --launch-file path: {path}")
    if not os.path.lexists(str(path)):
        return
    st = os.lstat(str(path))
    if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
        raise RuntimeError(f"Refusing to remove non-regular --launch-file: {path}")
    try:
        os.unlink(str(path))
    except FileNotFoundError:
        pass


def _read_fd_bounded(fd: int, max_bytes: int, label: Path) -> bytes:
    chunks: List[bytes] = []
    total = 0
    while True:
        chunk = os.read(fd, 65_536)
        if not chunk:
            break
        total += len(chunk)
        if total > max_bytes:
            raise RuntimeError(f"File exceeded size bound ({max_bytes} bytes): {label}")
        chunks.append(chunk)
    return b"".join(chunks)


def read_regular_file_bytes(path: Path, max_bytes: int) -> bytes:
    if has_disallowed_symlink(path):
        raise RuntimeError(f"Refusing symlink path: {path}")
    fd = os.open(str(path), os.O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            raise RuntimeError(f"Expected regular file: {path}")
        if st.st_size > max_bytes:
            raise RuntimeError(f"File exceeds size bound ({max_bytes} bytes): {path}")
        return _read_fd_bounded(fd, max_bytes, path)
    finally:
        os.close(fd)


def load_launch_argv(path: Path) -> Tuple[str, ...]:
    raw = read_regular_file_bytes(path, MAX_LAUNCH_FILE_BYTES)
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, ValueError) as exc:
        raise RuntimeError(f"Invalid launch-file JSON at {path}: {exc}") from exc
    if not isinstance(data, list) or not data:
        raise RuntimeError(f"Launch-file must contain a non-empty JSON array of strings: {path}")
    result: List[str] = []
    for idx, item in enumerate(data):
        if not isinstance(item, str) or not item or "\x00" in item:
            raise RuntimeError(f"Invalid argv entry at index {idx} in launch-file {path}")
        result.append(item)
    return tuple(result)


def hash_regular_file(path: Path) -> Optional[Tuple[str, int, int, int, int, str]]:
    try:
        fd = os.open(str(path), os.O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    except OSError:
        return None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            return None
        digest = hashlib.sha256()
        if st.st_size <= MAX_HASH_FILE_BYTES:
            remaining = MAX_HASH_FILE_BYTES
            while remaining > 0:
                chunk = os.read(fd, min(65_536, remaining))
                if not chunk:
                    break
                digest.update(chunk)
                remaining -= len(chunk)
            sha_hex = digest.hexdigest()
        else:
            sha_hex = f"oversize:{st.st_size}"
        return ("file", st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, sha_hex)
    finally:
        os.close(fd)


@dataclass(frozen=True)
class PointerState:
    bundle_path: str
    promoted_at: Optional[str]
    stat_sig: Tuple[int, int, int, int]


def extract_flag_value(argv: Sequence[str], flag: str) -> Optional[str]:
    for idx in range(len(argv) - 1):
        if argv[idx] == flag:
            return argv[idx + 1]
    return None


def read_pointer_state(path: Path) -> Optional[PointerState]:
    if not os.path.lexists(str(path)) or has_disallowed_symlink(path):
        return None
    try:
        fd = os.open(str(path), os.O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    except OSError:
        return None
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_POINTER_FILE_BYTES:
            return None
        raw = _read_fd_bounded(fd, MAX_POINTER_FILE_BYTES, path)
        data = json.loads(raw.decode("utf-8"))
        if not isinstance(data, dict):
            return None
        bundle_raw = data.get("bundlePath")
        if not isinstance(bundle_raw, str) or not bundle_raw:
            return None
        promoted_at = data.get("promotedAtISO8601")
        if promoted_at is not None and not isinstance(promoted_at, str):
            promoted_at = None
        return PointerState(
            bundle_path=os.path.realpath(bundle_raw),
            promoted_at=promoted_at,
            stat_sig=(st.st_dev, st.st_ino, st.st_mtime_ns, st.st_size),
        )
    except (OSError, RuntimeError, UnicodeDecodeError, ValueError):
        return None
    finally:
        os.close(fd)


class KqueueSourceWatcher:
    """Watches only `playground.json`, `Package.swift`, `Sources/` subdirs, and `.swift` inputs via macOS kqueue."""

    def __init__(self, source_root: Path) -> None:
        self.source_root = source_root
        self.kq = select.kqueue()
        self._entries: Dict[Path, Tuple[int, int, int]] = {}
        self._closed = False
        try:
            self.sync()
        except Exception:
            self.close()
            raise

    def watched_paths(self) -> Set[Path]:
        return set(self._entries.keys())

    def discover_targets_and_snapshot(self) -> Tuple[List[Tuple[Path, bool, int, int]], Dict[str, Tuple]]:
        try:
            root_st = os.lstat(str(self.source_root))
        except OSError as exc:
            raise SourceUnavailableError(f"Source directory vanished: {self.source_root}") from exc
        if stat.S_ISLNK(root_st.st_mode) or not stat.S_ISDIR(root_st.st_mode):
            raise SourceUnavailableError(f"Source directory is no longer a real directory: {self.source_root}")

        targets: List[Tuple[Path, bool, int, int]] = [
            (self.source_root, True, root_st.st_dev, root_st.st_ino),
        ]
        snapshot: Dict[str, Tuple] = {}

        for name in ROOT_MANIFEST_NAMES:
            manifest = self.source_root / name
            try:
                st = os.lstat(str(manifest))
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode):
                snapshot[name] = ("symlink", st.st_dev, st.st_ino, st.st_mtime_ns)
            elif stat.S_ISREG(st.st_mode):
                targets.append((manifest, False, st.st_dev, st.st_ino))
                fp = hash_regular_file(manifest)
                if fp is not None:
                    snapshot[name] = fp

        sources_dir = self.source_root / "Sources"
        sources_exists = False
        try:
            src_st = os.lstat(str(sources_dir))
            sources_exists = True
        except OSError:
            src_st = None

        if sources_exists and src_st is not None:
            if stat.S_ISLNK(src_st.st_mode):
                snapshot["Sources"] = ("symlink", src_st.st_dev, src_st.st_ino, src_st.st_mtime_ns)
            elif stat.S_ISDIR(src_st.st_mode):
                self._walk_sources_tree(sources_dir, src_st, targets, snapshot)
        else:
            # Flat-layout fallback when Sources is absent.
            try:
                with os.scandir(str(self.source_root)) as it:
                    for entry in sorted(it, key=lambda e: e.name):
                        if not entry.name.endswith(".swift"):
                            continue
                        p = self.source_root / entry.name
                        try:
                            st = os.lstat(str(p))
                        except OSError:
                            continue
                        if stat.S_ISLNK(st.st_mode):
                            snapshot[entry.name] = ("symlink", st.st_dev, st.st_ino, st.st_mtime_ns)
                        elif stat.S_ISREG(st.st_mode):
                            targets.append((p, False, st.st_dev, st.st_ino))
                            fp = hash_regular_file(p)
                            if fp is not None:
                                snapshot[entry.name] = fp
            except OSError:
                pass

        return targets, snapshot

    def _walk_sources_tree(
        self,
        sources_dir: Path,
        sources_st: os.stat_result,
        targets: List[Tuple[Path, bool, int, int]],
        snapshot: Dict[str, Tuple],
    ) -> None:
        stack: List[Tuple[Path, os.stat_result]] = [(sources_dir, sources_st)]
        while stack:
            cur_dir, cur_st = stack.pop()
            targets.append((cur_dir, True, cur_st.st_dev, cur_st.st_ino))
            try:
                with os.scandir(str(cur_dir)) as it:
                    entries = sorted(it, key=lambda e: e.name)
            except OSError:
                continue
            subdirs: List[Tuple[Path, os.stat_result]] = []
            for entry in entries:
                name = entry.name
                child = cur_dir / name
                rel = str(child.relative_to(self.source_root))
                try:
                    st = os.lstat(str(child))
                except OSError:
                    continue
                if stat.S_ISLNK(st.st_mode):
                    # Never open, follow, or descend into symlinks; record only link metadata.
                    snapshot[rel] = ("symlink", st.st_dev, st.st_ino, st.st_mtime_ns)
                    continue
                if stat.S_ISDIR(st.st_mode):
                    if name.startswith("."):
                        continue
                    subdirs.append((child, st))
                elif stat.S_ISREG(st.st_mode) and (
                    name.endswith(".swift") or ("Resources" in Path(rel).parts and not name.startswith("."))
                ):
                    targets.append((child, False, st.st_dev, st.st_ino))
                    fp = hash_regular_file(child)
                    if fp is not None:
                        snapshot[rel] = fp
            for subdir in reversed(subdirs):
                stack.append(subdir)

    def sync(self) -> Dict[str, Tuple]:
        targets, snapshot = self.discover_targets_and_snapshot()
        desired_paths: Set[Path] = set()

        for path, expect_dir, st_dev, st_ino in targets:
            desired_paths.add(path)
            existing = self._entries.get(path)
            if existing is not None and existing[1] == st_dev and existing[2] == st_ino:
                continue
            new_fd = self._open_vnode_fd(path, expect_dir)
            if new_fd is None:
                continue
            try:
                fst = os.fstat(new_fd)
                ev = select.kevent(
                    new_fd,
                    filter=select.KQ_FILTER_VNODE,
                    flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR,
                    fflags=VNODE_FLAGS,
                )
                self.kq.control([ev], 0, 0)
            except OSError:
                os.close(new_fd)
                continue
            if existing is not None:
                try:
                    os.close(existing[0])
                except OSError:
                    pass
            self._entries[path] = (new_fd, fst.st_dev, fst.st_ino)

        for stale_path in list(self._entries.keys()):
            if stale_path not in desired_paths:
                stale_fd, _, _ = self._entries.pop(stale_path)
                try:
                    os.close(stale_fd)
                except OSError:
                    pass

        return snapshot

    @staticmethod
    def _open_vnode_fd(path: Path, expect_dir: bool) -> Optional[int]:
        try:
            fd = os.open(str(path), O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        except OSError:
            return None
        try:
            fst = os.fstat(fd)
            if expect_dir and not stat.S_ISDIR(fst.st_mode):
                os.close(fd)
                return None
            if not expect_dir and not stat.S_ISREG(fst.st_mode):
                os.close(fd)
                return None
            return fd
        except OSError:
            os.close(fd)
            return None

    def register_read_fd(self, fd: int) -> None:
        ev = select.kevent(fd, filter=select.KQ_FILTER_READ, flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR)
        self.kq.control([ev], 0, 0)

    def watch_proc(self, pid: int) -> bool:
        ev = select.kevent(
            pid,
            filter=select.KQ_FILTER_PROC,
            flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT,
            fflags=select.KQ_NOTE_EXIT,
        )
        try:
            self.kq.control([ev], 0, 0)
            return True
        except OSError as exc:
            if exc.errno in (errno.ESRCH, errno.ENOENT):
                return False
            raise

    def unwatch_proc(self, pid: int) -> None:
        ev = select.kevent(pid, filter=select.KQ_FILTER_PROC, flags=select.KQ_EV_DELETE)
        try:
            self.kq.control([ev], 0, 0)
        except OSError:
            pass

    def wait(self, timeout: Optional[float]) -> List[select.kevent]:
        try:
            return self.kq.control([], 64, timeout)
        except InterruptedError:
            return []

    def close(self) -> None:
        if self._closed:
            return
        self._closed = True
        for fd, _, _ in self._entries.values():
            try:
                os.close(fd)
            except OSError:
                pass
        self._entries.clear()
        try:
            self.kq.close()
        except OSError:
            pass


class ManagedHost:
    """Supervises one child host process with `stdin=PIPE` and pointer-backed publish detection."""

    def __init__(
        self,
        argv: Tuple[str, ...],
        *,
        is_rollback: bool,
        publish_grace_s: float,
    ) -> None:
        self.argv = argv
        self.is_rollback = is_rollback
        self.publish_grace_s = publish_grace_s
        self._published = False
        self._stdin_closed = False

        ptr_raw = extract_flag_value(argv, "--promote-pointer")
        bundle_raw = extract_flag_value(argv, "--bundle")
        session = os.environ.get("MACHOO_DEV_WATCH_DIR")
        if session and not ptr_raw and Path(argv[0]).parent.parent == Path(session):
            ptr_raw = str(Path(session) / "active.json")
            bundle_raw = argv[0]
        self.pointer_path: Optional[Path] = Path(os.path.abspath(ptr_raw)) if ptr_raw else None
        self.expected_bundle: Optional[str] = os.path.realpath(bundle_raw) if bundle_raw else None
        self.pre_pointer: Optional[PointerState] = (
            read_pointer_state(self.pointer_path)
            if self.pointer_path is not None and self.expected_bundle is not None
            else None
        )

        self.proc = subprocess.Popen(
            list(argv),
            stdin=subprocess.PIPE,
            close_fds=True,
        )
        self.started_at = time.monotonic()

    @property
    def grace_deadline(self) -> Optional[float]:
        if self._published or (self.pointer_path is not None and self.expected_bundle is not None):
            return None
        return self.started_at + self.publish_grace_s

    @property
    def pid(self) -> int:
        return self.proc.pid

    def close_stdin(self) -> None:
        if self._stdin_closed:
            return
        self._stdin_closed = True
        if self.proc.stdin is not None:
            try:
                self.proc.stdin.close()
            except OSError:
                pass

    def check_published(self, now: Optional[float] = None) -> bool:
        if self._published:
            return True
        if self.pointer_path is not None and self.expected_bundle is not None:
            cur = read_pointer_state(self.pointer_path)
            if cur is None or cur.bundle_path != self.expected_bundle:
                return False
            if self.pre_pointer is None or self.pre_pointer.bundle_path != self.expected_bundle:
                self._published = True
                return True
            if cur.promoted_at != self.pre_pointer.promoted_at or cur.stat_sig != self.pre_pointer.stat_sig:
                self._published = True
                return True
            return False
        # Reaping a failed child late cannot prove that it was alive at the grace deadline.
        current = time.monotonic() if now is None else now
        if current >= self.started_at + self.publish_grace_s and self.proc.poll() is None:
            self._published = True
            return True
        return False

    def stop_gracefully(self, stop_timeout_s: float) -> int:
        self.close_stdin()
        if self.proc.poll() is not None:
            return self.proc.returncode
        try:
            return self.proc.wait(timeout=stop_timeout_s)
        except subprocess.TimeoutExpired:
            log_info(f"host pid {self.pid} did not exit within {stop_timeout_s:.2f}s after stdin EOF; sending SIGTERM")
        try:
            self.proc.terminate()
        except ProcessLookupError:
            return self.proc.wait()
        term_wait = min(1.0, max(0.1, stop_timeout_s))
        try:
            return self.proc.wait(timeout=term_wait)
        except subprocess.TimeoutExpired:
            log_info(f"host pid {self.pid} ignored SIGTERM; sending SIGKILL")
            try:
                self.proc.kill()
            except ProcessLookupError:
                pass
            return self.proc.wait()


def stop_prepare_process(proc: subprocess.Popen, timeout_s: float) -> None:
    if proc.poll() is not None:
        return
    try:
        proc.terminate()
    except ProcessLookupError:
        proc.wait()
        return
    try:
        proc.wait(timeout=min(1.0, max(0.1, timeout_s)))
    except subprocess.TimeoutExpired:
        try:
            proc.kill()
        except ProcessLookupError:
            pass
        proc.wait()


class PlaygroundWatchSupervisor:
    """Pure event-driven kqueue supervisor coordinating prepare builds and host reloads."""

    def __init__(
        self,
        source_root: Path,
        launch_file: Path,
        prepare_argv: Tuple[str, ...],
        *,
        debounce_s: float = 0.15,
        stop_timeout_s: float = 3.0,
        publish_grace_s: float = 0.5,
        on_launch=None,
    ) -> None:
        self.source_root = source_root
        self.on_launch = on_launch
        self.launch_file = launch_file
        self.prepare_argv = prepare_argv
        self.debounce_s = debounce_s
        self.stop_timeout_s = stop_timeout_s
        self.publish_grace_s = publish_grace_s

        self.watcher = KqueueSourceWatcher(source_root)
        self.active_host: Optional[ManagedHost] = None
        self.last_good_argv: Optional[Tuple[str, ...]] = None
        self.prepare_proc: Optional[subprocess.Popen] = None

        self.last_built_snapshot: Dict[str, Tuple] = {}
        self.build_start_snapshot: Dict[str, Tuple] = {}
        self.last_seen_snapshot: Dict[str, Tuple] = {}
        self.dirty_during_prepare = False
        self.debounce_deadline: Optional[float] = None
        self.source_missing_deadline: Optional[float] = None
        self.stop_signal: Optional[int] = None

        self._sig_r, self._sig_w = os.pipe()
        os.set_blocking(self._sig_r, False)
        os.set_blocking(self._sig_w, False)
        self._prev_wakeup_fd = -1
        self._prev_sigint = None
        self._prev_sigterm = None

    def next_timeout(self, now: Optional[float] = None) -> Optional[float]:
        """Returns `None` when idle so kqueue blocks without polling."""
        if self.stop_signal is not None:
            return 0.0
        current = time.monotonic() if now is None else now
        deadlines = [d for d in (self.debounce_deadline, self.source_missing_deadline) if d is not None]
        if self.active_host is not None:
            grace = self.active_host.grace_deadline
            if grace is not None:
                deadlines.append(grace)
        if not deadlines:
            return None
        return max(0.0, min(deadlines) - current)

    def _install_signals(self) -> None:
        self.watcher.register_read_fd(self._sig_r)
        self._prev_wakeup_fd = signal.set_wakeup_fd(self._sig_w, warn_on_full_buffer=False)

        def on_signal(signum: int, _frame: object) -> None:
            if self.stop_signal is None:
                self.stop_signal = signum

        self._prev_sigint = signal.signal(signal.SIGINT, on_signal)
        self._prev_sigterm = signal.signal(signal.SIGTERM, on_signal)

    def _restore_signals(self) -> None:
        if self._prev_sigint is not None:
            signal.signal(signal.SIGINT, self._prev_sigint)
            self._prev_sigint = None
        if self._prev_sigterm is not None:
            signal.signal(signal.SIGTERM, self._prev_sigterm)
            self._prev_sigterm = None
        if self._prev_wakeup_fd != -1:
            try:
                signal.set_wakeup_fd(self._prev_wakeup_fd)
            except (ValueError, OSError):
                pass
            self._prev_wakeup_fd = -1
        for fd in (self._sig_r, self._sig_w):
            if fd >= 0:
                try:
                    os.close(fd)
                except OSError:
                    pass
        self._sig_r = -1
        self._sig_w = -1

    def _drain_signal_pipe(self) -> None:
        while True:
            try:
                data = os.read(self._sig_r, 64)
                if not data:
                    break
            except BlockingIOError:
                break
            except OSError:
                break

    def _start_prepare(self) -> None:
        self.debounce_deadline = None
        try:
            self.build_start_snapshot = self.watcher.sync()
        except SourceUnavailableError:
            if self.source_missing_deadline is None:
                self.source_missing_deadline = time.monotonic() + max(0.05, self.debounce_s)
            return
        self.last_seen_snapshot = self.build_start_snapshot
        self.dirty_during_prepare = False

        try:
            remove_stale_launch_file(self.launch_file)
        except RuntimeError as exc:
            log_info(f"refused stale launch-file cleanup: {exc}; keeping active host")
            self.last_built_snapshot = self.build_start_snapshot
            return

        try:
            self.prepare_proc = subprocess.Popen(
                list(self.prepare_argv),
                stdin=subprocess.DEVNULL,
                close_fds=True,
            )
        except OSError as exc:
            log_info(f"failed to start prepare command: {exc}; keeping active host")
            self.last_built_snapshot = self.build_start_snapshot
            self.prepare_proc = None
            return

        self.watcher.watch_proc(self.prepare_proc.pid)

    def _launch_host(self, argv: Tuple[str, ...], *, is_rollback: bool) -> None:
        try:
            host = ManagedHost(
                argv,
                is_rollback=is_rollback,
                publish_grace_s=self.publish_grace_s,
            )
        except OSError as exc:
            log_info(f"failed to spawn host command: {exc}")
            if not is_rollback and self.last_good_argv is not None and self.last_good_argv != argv:
                log_info("rolling back once to previous immutable host argv")
                self._launch_host(self.last_good_argv, is_rollback=True)
            return

        self.active_host = host
        self.watcher.watch_proc(host.pid)
        if self.on_launch:
            self.on_launch(argv, self.last_good_argv)

    def _handle_host_exit(self) -> Optional[int]:
        if self.active_host is None:
            return None
        if self.active_host.proc.poll() is None:
            return None

        exited = self.active_host
        self.active_host = None
        self.watcher.unwatch_proc(exited.pid)
        rc = exited.proc.wait()
        exited.close_stdin()

        if rc == 0:
            log_info("host exited cleanly (status 0); ending watch")
            return 0

        if exited.check_published():
            self.last_good_argv = exited.argv
            log_info(f"host pid {exited.pid} exited unexpectedly (status {rc}) after publishing; waiting for next save")
            return None

        if (
            not exited.is_rollback
            and self.last_good_argv is not None
            and self.last_good_argv != exited.argv
            and self.prepare_proc is None
        ):
            log_info(
                f"new activation exited (status {rc}) before publishing; "
                "retrying previous immutable host argv once"
            )
            self._launch_host(self.last_good_argv, is_rollback=True)
            return None

        log_info(
            f"host pid {exited.pid} exited (status {rc}) before publishing "
            "(skipping rollback loop); waiting for next save"
        )
        return None

    def _handle_prepare_exit(self) -> Optional[int]:
        if self.prepare_proc is None:
            return None
        if self.prepare_proc.poll() is None:
            return None

        proc = self.prepare_proc
        self.prepare_proc = None
        self.watcher.unwatch_proc(proc.pid)
        rc = proc.wait()
        self.last_built_snapshot = self.build_start_snapshot

        # Respect Close button (exit 0) if user closed the host while prepare was running.
        if self.active_host is not None and self.active_host.proc.poll() is not None:
            exit_result = self._handle_host_exit()
            if exit_result is not None:
                return exit_result

        if rc != 0:
            log_info(f"prepare failed (status {rc}); retaining prior host")
        else:
            try:
                new_argv = load_launch_argv(self.launch_file)
            except RuntimeError as exc:
                log_info(f"{exc}; retaining prior host")
            else:
                if self.active_host is not None:
                    prior = self.active_host
                    if prior.proc.poll() is not None:
                        exit_result = self._handle_host_exit()
                        if exit_result is not None:
                            return exit_result
                    else:
                        if prior.check_published():
                            self.last_good_argv = prior.argv
                        self.active_host = None
                        self.watcher.unwatch_proc(prior.pid)
                        prior.stop_gracefully(self.stop_timeout_s)
                if self.stop_signal is not None:
                    return 128 + self.stop_signal
                self._launch_host(new_argv, is_rollback=False)

        # Re-check watched tree so edits made during prepare always schedule a trailing rebuild.
        try:
            post_snapshot = self.watcher.sync()
        except SourceUnavailableError:
            self.debounce_deadline = None
            if self.source_missing_deadline is None:
                self.source_missing_deadline = time.monotonic() + max(0.05, self.debounce_s)
            return None

        if self.dirty_during_prepare or post_snapshot != self.build_start_snapshot:
            self.dirty_during_prepare = False
            self.last_seen_snapshot = post_snapshot
            self.debounce_deadline = time.monotonic() + self.debounce_s
        return None

    def _handle_vnode_change(self) -> None:
        try:
            cur_snapshot = self.watcher.sync()
        except SourceUnavailableError:
            self.debounce_deadline = None
            if self.source_missing_deadline is None:
                self.source_missing_deadline = time.monotonic() + max(0.05, self.debounce_s)
            return

        self.source_missing_deadline = None
        if self.prepare_proc is not None:
            if cur_snapshot != self.build_start_snapshot:
                self.dirty_during_prepare = True
                self.last_seen_snapshot = cur_snapshot
            return

        if self.debounce_deadline is not None:
            if cur_snapshot != self.last_seen_snapshot:
                self.last_seen_snapshot = cur_snapshot
                self.debounce_deadline = time.monotonic() + self.debounce_s
            return

        if cur_snapshot != self.last_built_snapshot:
            self.last_seen_snapshot = cur_snapshot
            self.debounce_deadline = time.monotonic() + self.debounce_s

    def _shutdown(self) -> None:
        if self.prepare_proc is not None:
            proc = self.prepare_proc
            self.prepare_proc = None
            self.watcher.unwatch_proc(proc.pid)
            stop_prepare_process(proc, self.stop_timeout_s)
        if self.active_host is not None:
            host = self.active_host
            self.active_host = None
            self.watcher.unwatch_proc(host.pid)
            host.stop_gracefully(self.stop_timeout_s)
        self._restore_signals()
        self.watcher.close()

    def run(self) -> int:
        self._install_signals()
        try:
            self._start_prepare()
            while True:
                if self.stop_signal is not None:
                    return 128 + self.stop_signal

                if self.prepare_proc is not None and self.prepare_proc.poll() is not None:
                    done = self._handle_prepare_exit()
                    if done is not None:
                        return done
                    continue

                if self.active_host is not None and self.active_host.proc.poll() is not None:
                    done = self._handle_host_exit()
                    if done is not None:
                        return done
                    continue

                now = time.monotonic()
                # Only legacy launches without a readiness file need this one-shot wakeup.
                if self.active_host is not None:
                    grace = self.active_host.grace_deadline
                    if grace is not None and now >= grace:
                        self.active_host.check_published(now)
                if self.source_missing_deadline is not None and now >= self.source_missing_deadline:
                    try:
                        self.watcher.sync()
                    except SourceUnavailableError as exc:
                        log_info(f"{exc}; stopping watch")
                        return 1
                    self._handle_vnode_change()
                    continue

                if self.prepare_proc is None and self.debounce_deadline is not None and now >= self.debounce_deadline:
                    self._start_prepare()
                    continue

                events = self.watcher.wait(self.next_timeout(now))
                saw_vnode = False
                for ev in events:
                    if ev.filter == select.KQ_FILTER_READ and ev.ident == self._sig_r:
                        self._drain_signal_pipe()
                    elif ev.filter == select.KQ_FILTER_VNODE:
                        saw_vnode = True
                    elif ev.filter == select.KQ_FILTER_PROC:
                        # Actual reaps happen cleanly at top of loop via `.poll()`.
                        pass

                if self.stop_signal is not None:
                    return 128 + self.stop_signal

                if saw_vnode:
                    self._handle_vnode_change()
        finally:
            self._shutdown()


def parse_cli(argv: Sequence[str]) -> argparse.Namespace:
    if "--" not in argv:
        raise SystemExit("Usage: watch.py --source <abs> --launch-file <abs> -- <prepare-argv...>")
    sep = argv.index("--")
    watch_args = list(argv[:sep])
    prepare_argv = list(argv[sep + 1 :])

    parser = argparse.ArgumentParser(
        prog="watch.py",
        description="Event-driven macOS kqueue watcher for standalone Swift packages.",
    )
    parser.add_argument("--source", required=True, help="Absolute path to extension source directory.")
    parser.add_argument("--launch-file", required=True, help="Absolute managed path for prepare launch argv JSON.")
    parser.add_argument("--debounce-ms", type=float, default=150.0, help="Quiet debounce window in milliseconds.")
    parser.add_argument("--stop-timeout-ms", type=float, default=3000.0, help="Graceful stdin-EOF wait timeout in ms.")
    parser.add_argument(
        "--publish-grace-ms",
        type=float,
        default=500.0,
        help="Fallback publish grace window in ms when host argv omits --promote-pointer/--bundle.",
    )
    ns = parser.parse_args(watch_args)

    if ns.debounce_ms < 0:
        parser.error("--debounce-ms must be >= 0")
    if ns.stop_timeout_ms <= 0:
        parser.error("--stop-timeout-ms must be > 0")
    if ns.publish_grace_ms < 0:
        parser.error("--publish-grace-ms must be >= 0")
    if not prepare_argv or any(not arg or "\x00" in arg for arg in prepare_argv):
        parser.error("Missing or invalid prepare command argv after '--'")

    try:
        ns.source_root = validate_absolute_source(ns.source)
        ns.launch_path = validate_absolute_launch_file(ns.launch_file)
    except ValueError as exc:
        parser.error(str(exc))

    ns.prepare_argv = tuple(prepare_argv)
    return ns


def main(argv: Optional[Sequence[str]] = None) -> int:
    if sys.platform != "darwin":
        sys.stderr.write("watch.py requires macOS kqueue support.\n")
        return 1
    ns = parse_cli(sys.argv[1:] if argv is None else argv)
    supervisor = PlaygroundWatchSupervisor(
        source_root=ns.source_root,
        launch_file=ns.launch_path,
        prepare_argv=ns.prepare_argv,
        debounce_s=ns.debounce_ms / 1000.0,
        stop_timeout_s=ns.stop_timeout_ms / 1000.0,
        publish_grace_s=ns.publish_grace_ms / 1000.0,
    )
    return supervisor.run()


if __name__ == "__main__":
    sys.exit(main())
