"""
Launcher for the on-device lute-v3 server.

Called by the Android Kotlin bridge via Chaquopy. We:
  1. Capture stdout/stderr into a thread-safe ring buffer so the
     Kotlin bridge can show the last N log lines for debugging.
  2. Spawn a background daemon thread that runs `lute.main.start(...)`.
  3. Return a handle object the Kotlin side can poll, stop, and read
     logs from.

Chaquopy redirects the original sys.stdout/sys.stderr to logcat
(tags `python.stdout` / `python.stderr`), so the lines we tee to
the original stream also appear in `adb logcat`.
"""

import os
import sys
import threading
import traceback
from collections import deque


# Number of log lines kept in the ring buffer.
LOG_BUFFER_SIZE = 200

# Kotlin bridge object (the EmbeddedServerBridge instance passed into
# start()). Lets Python call back into the main app process for
# operations Chaquopy's Python cannot do (e.g. writing into the
# backup subdir). Set when the server is started via the bridge.
_BRIDGE = None


class _LogCapture:
    """Thread-safe ring buffer + tee to original stream.

    The original stream is whatever Chaquopy has wired sys.stdout to;
    writing to it preserves the logcat redirect, so we don't lose
    output to `adb logcat`.
    """

    def __init__(self, original):
        self._original = original
        self._lock = threading.Lock()
        self._buf = deque(maxlen=LOG_BUFFER_SIZE)

    def write(self, msg):
        if not msg:
            return
        # Tee to the original stream (preserves logcat redirection).
        try:
            self._original.write(msg)
        except Exception:
            pass
        # Split multi-line messages and append each line.
        for line in (msg.splitlines() or [msg]):
            with self._lock:
                self._buf.append(line)

    def flush(self):
        try:
            self._original.flush()
        except Exception:
            pass

    def lines(self):
        with self._lock:
            return list(self._buf)


class _ServerHandle:
    """Thread-safe handle returned to the Kotlin caller."""

    def __init__(self, port, thread, stop_event, log_capture):
        self._port = port
        self._thread = thread
        self._stop_event = stop_event
        self._log = log_capture
        self._error = None
        self._ready_event = threading.Event()
        self._lock = threading.Lock()
        self._server = None

    def set_server(self, server):
        with self._lock:
            self._server = server

    def clear_server(self):
        with self._lock:
            self._server = None

    def is_alive(self):
        if self._stop_event.is_set():
            return False
        return self._thread.is_alive()

    def port(self):
        return self._port

    def _request_shutdown(self, server):
        # Ask waitress's asyncore loop to close the server and all
        # active channels from inside the loop thread. Connecting to
        # the port is not enough to stop waitress (the loop stays
        # alive while anything is in its socket map).
        def _close_all():
            try:
                from waitress import wasyncore

                wasyncore.close_all(server._map, ignore_all=True)
            except Exception:
                try:
                    server.close()
                except Exception:
                    pass

        try:
            server.trigger.pull_trigger(_close_all)
        except Exception:
            _close_all()

    def stop(self):
        self._stop_event.set()
        with self._lock:
            server = self._server
        if server is not None:
            self._request_shutdown(server)
        self._thread.join(timeout=5.0)

    def last_error(self):
        return self._error

    def log_lines(self):
        return self._log.lines()

    def mark_ready(self):
        self._ready_event.set()

    def is_ready(self):
        return self._ready_event.is_set()


def _run_lute(port, datapath, config_path, stop_event, log_capture, handle):
    """Body of the server thread. Installs log capture, runs lute."""

    # Replace sys.stdout/sys.stderr with a tee that captures into our
    # ring buffer while still forwarding to the original (which goes
    # to logcat).
    sys.stdout = _LogCapture(sys.stdout)  # type: ignore[assignment]
    sys.stderr = _LogCapture(sys.stderr)  # type: ignore[assignment]

    try:
        # chdir to the data dir so any relative paths (e.g. "config.yml"
        # in lute.main) resolve there. lute reads --config and overrides
        # the default configdir, but cwd still matters for anything
        # that looks at the current directory.
        os.makedirs(datapath, exist_ok=True)
        os.chdir(datapath)
        print(f"[launcher] data dir: {datapath}")
        print(f"[launcher] config:   {config_path}")
        print(f"[launcher] port:     {port}")

        # Stub the natto (MeCab) module before importing lute. lute's
        # JapaneseParser does `from natto import MeCab` at module
        # scope, but natto is a C extension we don't ship. Installing
        # a stub lets the import succeed; lute's own is_supported()
        # check still returns False because instantiating MeCab()
        # throws, and that's caught.
        import types

        class _StubMecab:
            """Stub that mimics the natto MeCab interface enough to
            make `from natto import MeCab` succeed, but always
            raises on instantiation so lute's is_supported() check
            returns False. Supports being used as a context manager
            in case the test path doesn't go through __init__."""

            def __init__(self, *args, **kwargs):
                raise RuntimeError(
                    "MeCab is not bundled in the on-device build"
                )

            def __enter__(self):
                raise RuntimeError(
                    "MeCab is not bundled in the on-device build"
                )

            def __exit__(self, exc_type, exc, tb):
                return False

        natto_stub = types.ModuleType("natto")
        natto_stub.MeCab = _StubMecab
        sys.modules["natto"] = natto_stub
        print("[launcher] natto stub installed")

        # Skip the demo-data loader. The upstream lute-v3 v3.10.1
        # release has an empty db/language_defs/ directory, so the
        # demo data load fails with "Missing language def name Arabic".
        # The fix: install a sys.modules hook that monkey-patches
        # DemoService.should_load_demo_data to return False the moment
        # the lute.db.demo module is loaded. The first time it's called
        # is by data_initialization, by which point the hook is in
        # place.
        _demo_patched = {"value": False}

        def _patch_demo_module():
            if _demo_patched["value"]:
                return
            import lute.db.demo as _demo_mod  # noqa: PLC0415
            # In lute.db.demo, the class is named `Service`. The alias
            # `DemoService` only exists in lute.app_factory, which is
            # already loaded by now. Patching the class on the
            # source module affects all references including the alias.
            _demo_mod.Service.should_load_demo_data = lambda self: False
            _demo_patched["value"] = True
            print("[launcher] demo-data loader disabled")

        # Install a post-import hook: wrap any MetaPathFinder's loader
        # for "lute.db.demo" so our patch runs after the module loads.
        class _DemoPatcherFinder:
            def find_spec(self, name, path, target=None):
                if name != "lute.db.demo" or _demo_patched["value"]:
                    return None
                for finder in sys.meta_path:
                    if finder is self:
                        continue
                    if not hasattr(finder, "find_spec"):
                        continue
                    spec = finder.find_spec(name, path, target)
                    if spec is None or spec.loader is None:
                        continue

                    original_loader = spec.loader

                    class _WrappedLoader:
                        def create_module(self, spec):
                            return None

                        def exec_module(self, module):
                            original_loader.exec_module(module)
                            _patch_demo_module()

                    spec.loader = _WrappedLoader()
                    return spec
                return None

        sys.meta_path.insert(0, _DemoPatcherFinder())

        # Build the argv lute expects.
        sys.argv = [
            "lute",
            "--local",  # bind to 127.0.0.1, not 0.0.0.0
            "--port", str(port),
            "--config", config_path,
        ]

        # Importing lute.main starts the parse machinery; do it now
        # so any import-time errors surface here rather than in the
        # background thread. lute's Japanese parser (MeCab/natto) is
        # not in our Chaquopy build, but lute handles that gracefully
        # by returning is_supported()=False and filtering Japanese
        # out of supported_parsers() at startup.
        print("[launcher] importing lute.main…")
        import lute.main as _lute_main

        # Replace waitress.serve (already imported into lute.main's
        # namespace) with a wrapper that creates the server directly
        # and hands us the object. That lets stop() close the
        # listening socket and active channels so server.run() exits
        # instead of blocking forever in waitress's asyncore loop.
        def _serve(app, host="127.0.0.1", port=8080, **kwargs):
            if stop_event.is_set():
                return
            from waitress.server import create_server

            server = create_server(app, host=host, port=port, **kwargs)
            handle.set_server(server)
            try:
                if stop_event.is_set():
                    return
                server.run()
            finally:
                handle.clear_server()
                try:
                    server.task_dispatcher.shutdown()
                except Exception:
                    pass
                try:
                    from waitress import wasyncore

                    wasyncore.close_all(server._map, ignore_all=True)
                except Exception:
                    pass

        _lute_main.serve = _serve
        print("[launcher] lute.main imported OK")

        # Mark the handle as ready so Kotlin knows the server is up
        # *before* it polls /info. Belt-and-suspenders; the /info poll
        # is the real signal.
        handle.mark_ready()
        print("[launcher] starting waitress…")

        # Run lute. This blocks until the waitress server exits.
        _lute_main.start()
        print("[launcher] waitress exited cleanly")

    except SystemExit:
        # waitress calls sys.exit(0) on clean shutdown.
        pass
    except Exception as e:
        traceback.print_exc()
        handle._error = "{}: {}".format(type(e).__name__, e)
        print("[launcher] FATAL: " + handle._error, file=sys.stderr)


_ServerHandle._current = None


def start(port, datapath, config_path, bridge=None):
    """
    Spawn lute.main in a background thread and return a handle.

    `bridge` is the Kotlin EmbeddedServerBridge object (or None when
    not running on-device). It lets Python delegate operations to the
    main app process via `mirror_images_from_host`.
    """
    global _BRIDGE
    _BRIDGE = bridge
    stop_event = threading.Event()
    log_capture = _LogCapture(sys.stdout)
    handle = _ServerHandle(port, None, stop_event, log_capture)
    thread = threading.Thread(
        target=_run_lute,
        args=(port, datapath, config_path, stop_event, log_capture, handle),
        name="lute-server",
        daemon=True,
    )
    handle._thread = thread
    _ServerHandle._current = handle
    thread.start()
    return handle


def mirror_images_from_host(src_dir, dst_dir):
    """
    Mirror src_dir into dst_dir using the Kotlin bridge in the main
    app process. Chaquopy's Python can't create files inside the
    backup subdir (EACCES), but the main process can. Returns True on
    success, False if the bridge is unavailable or the copy fails.
    """
    if _BRIDGE is None:
        return False
    try:
        return bool(_BRIDGE.mirrorImages(src_dir, dst_dir))
    except Exception as e:
        print(
            f"[launcher] mirror_images_from_host failed: {type(e).__name__}: {e}",
            file=__import__("sys").stderr,
        )
        return False
