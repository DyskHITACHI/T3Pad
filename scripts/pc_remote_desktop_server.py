#!/usr/bin/env python3
"""
T3Pad PC Remote Desktop Server (Screen Bridge + Input Control).

Streams live compressed JPEG frames over RFC 6455 WebSocket (`/ws`) and HTTP (`/frame.jpg`)
and executes normalized pointer/keyboard/hotkey commands (`move`, `click`, `mousedown`,
`mouseup`, `scroll`, `text`, `hotkey`) via `pyautogui` + `mss` + `Pillow`.

Quick start on Windows 11:
  pip install mss pillow pyautogui
  python scripts/pc_remote_desktop_server.py --port 8790
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import hmac
import http.server
import io
import json
import os
import secrets
import socket
import socketserver
import struct
import threading
import time
import urllib.parse
from pathlib import Path
from typing import Any

AUTH_PATH = Path(os.environ.get("T3_USERDATA_DIR", Path.home() / ".t3" / "userdata")) / "t3pad_rdp_auth.json"
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

try:
    import mss  # type: ignore
except ImportError:
    mss = None  # type: ignore

try:
    from PIL import Image  # type: ignore
except ImportError:
    Image = None  # type: ignore

try:
    import pyautogui  # type: ignore
    pyautogui.FAILSAFE = False
except ImportError:
    pyautogui = None  # type: ignore


def load_or_create_token(custom_token: str | None = None) -> str:
    AUTH_PATH.parent.mkdir(parents=True, exist_ok=True)
    if custom_token:
        AUTH_PATH.write_text(json.dumps({"token": custom_token}, indent=2), "utf-8")
        return custom_token
    if AUTH_PATH.exists():
        try:
            obj = json.loads(AUTH_PATH.read_text("utf-8"))
            tok = str(obj.get("token") or "").strip()
            if tok:
                return tok
        except Exception:
            pass
    tok = secrets.token_urlsafe(24)
    AUTH_PATH.write_text(json.dumps({"token": tok}, indent=2), "utf-8")
    return tok


def capture_jpeg_frame(quality: int = 75, max_width: int = 1920) -> tuple[bytes, int, int]:
    if mss is None or Image is None:
        raise RuntimeError("Zainstaluj zależności: pip install mss pillow pyautogui")
    with mss.mss() as sct:
        mon = sct.monitors[1] if len(sct.monitors) > 1 else sct.monitors[0]
        raw = sct.grab(mon)
        img = Image.frombytes("RGB", raw.size, raw.bgra, "raw", "BGRX")
        w, h = img.size
        if w > max_width:
            ratio = max_width / float(w)
            img = img.resize((max_width, max(1, int(h * ratio))), Image.Resampling.BILINEAR)
        buf = io.BytesIO()
        img.save(buf, format="JPEG", quality=max(25, min(95, quality)), optimize=True)
        return buf.getvalue(), mon["width"], mon["height"]


def execute_control_event(payload: dict[str, Any]) -> None:
    if pyautogui is None:
        return
    screen_w, screen_h = pyautogui.size()
    ev_type = str(payload.get("type") or "")

    def to_px(obj: dict[str, Any]) -> tuple[int, int]:
        nx = min(1.0, max(0.0, float(obj.get("x", 0.5))))
        ny = min(1.0, max(0.0, float(obj.get("y", 0.5))))
        return int(nx * max(1, screen_w - 1)), int(ny * max(1, screen_h - 1))

    if ev_type == "move":
        px, py = to_px(payload)
        pyautogui.moveTo(px, py)
    elif ev_type == "click":
        px, py = to_px(payload)
        btn = str(payload.get("button") or "left")
        cnt = int(payload.get("count") or 1)
        pyautogui.click(x=px, y=py, clicks=cnt, button=btn)
    elif ev_type == "mousedown":
        px, py = to_px(payload)
        btn = str(payload.get("button") or "left")
        pyautogui.mouseDown(x=px, y=py, button=btn)
    elif ev_type == "mouseup":
        px, py = to_px(payload)
        btn = str(payload.get("button") or "left")
        pyautogui.mouseUp(x=px, y=py, button=btn)
    elif ev_type == "scroll":
        dy = int(float(payload.get("dy") or 0))
        if dy != 0:
            pyautogui.scroll(dy)
    elif ev_type == "text":
        txt = str(payload.get("text") or "")
        if txt:
            pyautogui.write(txt, interval=0.01)
    elif ev_type == "hotkey":
        raw_keys = payload.get("keys") or []
        key_map = {"cmd": "win", "win": "win", "ctrl": "ctrl", "alt": "alt", "esc": "esc", "enter": "enter", "tab": "tab", "backspace": "backspace", "delete": "delete"}
        keys = [key_map.get(str(k).lower(), str(k).lower()) for k in raw_keys if k]
        if len(keys) == 1:
            pyautogui.press(keys[0])
        elif len(keys) > 1:
            pyautogui.hotkey(*keys)


def ws_encode_frame(opcode: int, data: bytes) -> bytes:
    header = bytearray([0x80 | (opcode & 0x0F)])
    n = len(data)
    if n < 126:
        header.append(n)
    elif n < 65536:
        header.append(126)
        header.extend(struct.pack("!H", n))
    else:
        header.append(127)
        header.extend(struct.pack("!Q", n))
    return bytes(header) + data


def ws_read_frame(sock: socket.socket) -> tuple[int, bytes] | None:
    def recv_exact(count: int) -> bytes | None:
        buf = bytearray()
        while len(buf) < count:
            chunk = sock.recv(count - len(buf))
            if not chunk:
                return None
            buf.extend(chunk)
        return bytes(buf)

    hdr = recv_exact(2)
    if not hdr:
        return None
    b1, b2 = hdr[0], hdr[1]
    opcode = b1 & 0x0F
    masked = (b2 & 0x80) != 0
    length = b2 & 0x7F
    if length == 126:
        ext = recv_exact(2)
        if not ext:
            return None
        length = struct.unpack("!H", ext)[0]
    elif length == 127:
        ext = recv_exact(8)
        if not ext:
            return None
        length = struct.unpack("!Q", ext)[0]

    mask_key = recv_exact(4) if masked else b""
    if masked and mask_key is None:
        return None
    payload = recv_exact(length) if length > 0 else b""
    if payload is None:
        return None
    if masked and mask_key:
        payload = bytes(payload[i] ^ mask_key[i % 4] for i in range(len(payload)))
    return opcode, payload


class ThreadedRemoteDesktopServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


def make_handler(server_token: str):
    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            pass

        def _is_authorized(self, qs: dict[str, list[str]]) -> bool:
            auth = self.headers.get("Authorization", "")
            tok = auth[7:].strip() if auth.startswith("Bearer ") else ((qs.get("token") or [""])[0])
            return bool(tok) and hmac.compare_digest(tok, server_token)

        def _send_json(self, code: int, obj: Any) -> None:
            body = json.dumps(obj).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)

            if parsed.path in ("/health", "/api/health"):
                self._send_json(200, {"ok": True, "host": socket.gethostname()})
                return

            if not self._is_authorized(qs):
                self._send_json(401, {"error": "Unauthorized"})
                return

            if parsed.path == "/frame.jpg":
                quality = int((qs.get("q") or ["75"])[0])
                try:
                    jpeg, _, _ = capture_jpeg_frame(quality=quality)
                    self.send_response(200)
                    self.send_header("Content-Type", "image/jpeg")
                    self.send_header("Content-Length", str(len(jpeg)))
                    self.send_header("Cache-Control", "no-store")
                    self.end_headers()
                    self.wfile.write(jpeg)
                except Exception as exc:
                    self._send_json(500, {"error": str(exc)})
                return

            if parsed.path == "/ws" and self.headers.get("Upgrade", "").lower() == "websocket":
                key = self.headers.get("Sec-WebSocket-Key", "")
                accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode("ascii")).digest()).decode("ascii")
                self.send_response(101, "Switching Protocols")
                self.send_header("Upgrade", "websocket")
                self.send_header("Connection", "Upgrade")
                self.send_header("Sec-WebSocket-Accept", accept)
                self.end_headers()

                fps = max(2, min(24, int((qs.get("fps") or ["12"])[0])))
                quality = max(30, min(90, int((qs.get("q") or ["75"])[0])))
                self._serve_websocket(fps=fps, quality=quality)
                return

            self._send_json(404, {"error": "Not found"})

        def do_POST(self) -> None:
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            if not self._is_authorized(qs):
                self._send_json(401, {"error": "Unauthorized"})
                return
            if parsed.path == "/control":
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length) if length > 0 else b"{}"
                payload = json.loads(raw.decode("utf-8"))
                execute_control_event(payload)
                self._send_json(200, {"ok": True})
                return
            self._send_json(404, {"error": "Not found"})

        def _serve_websocket(self, fps: int, quality: int) -> None:
            stop_event = threading.Event()
            send_lock = threading.Lock()
            sock = self.connection

            def reader_loop() -> None:
                try:
                    while not stop_event.is_set():
                        frame = ws_read_frame(sock)
                        if frame is None:
                            break
                        opcode, payload = frame
                        if opcode == 0x8:  # Close
                            break
                        if opcode == 0x9:  # Ping
                            with send_lock:
                                sock.sendall(ws_encode_frame(0xA, payload))
                            continue
                        if opcode in (0x1, 0x2) and payload:
                            try:
                                obj = json.loads(payload.decode("utf-8"))
                                execute_control_event(obj)
                            except Exception:
                                pass
                except Exception:
                    pass
                finally:
                    stop_event.set()

            reader = threading.Thread(target=reader_loop, daemon=True)
            reader.start()

            interval = 1.0 / float(fps)
            try:
                while not stop_event.is_set():
                    t0 = time.monotonic()
                    try:
                        jpeg, _, _ = capture_jpeg_frame(quality=quality)
                        packet = ws_encode_frame(0x2, jpeg)
                        with send_lock:
                            sock.sendall(packet)
                    except Exception:
                        break
                    dt = time.monotonic() - t0
                    if dt < interval:
                        time.sleep(interval - dt)
            finally:
                stop_event.set()

    return Handler


def main() -> None:
    parser = argparse.ArgumentParser(description="T3Pad PC Remote Desktop Server")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=8790)
    parser.add_argument("--token", default=None)
    args = parser.parse_args()

    tok = load_or_create_token(args.token)
    server = ThreadedRemoteDesktopServer((args.host, args.port), make_handler(tok))
    print(f"T3Pad Pulpit PC Server listening on {args.host}:{args.port}")
    print(f"Access Token: {tok}")
    server.serve_forever()


if __name__ == "__main__":
    main()
