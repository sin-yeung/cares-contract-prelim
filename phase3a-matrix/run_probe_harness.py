#!/usr/bin/env python3
"""Helper to run probes with either a quiet loopback UDP sink or a minimal A-record DNS responder."""
import socket
import struct
import subprocess
import sys
import threading


def parse_qname(pkt: bytes, offset: int = 12):
    labels = []
    idx = offset
    while idx < len(pkt):
        length = pkt[idx]
        idx += 1
        if length == 0:
            break
        labels.append(pkt[idx : idx + length].decode("ascii", errors="replace"))
        idx += length
    return ".".join(labels), idx


def run_with_quiet_sink(port: int, cmd: list[str], stdout_path: str, stderr_path: str) -> int:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", port))
    try:
        with open(stdout_path, "wb") as fout, open(stderr_path, "wb") as ferr:
            p = subprocess.run(cmd, stdout=fout, stderr=ferr, timeout=30)
            return p.returncode
    finally:
        s.close()


def run_with_dns_mock(port: int, cmd: list[str], stdout_path: str, stderr_path: str) -> int:
    stop_event = threading.Event()
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", port))
    s.settimeout(0.1)

    def serve():
        while not stop_event.is_set():
            try:
                data, addr = s.recvfrom(4096)
            except socket.timeout:
                continue
            except OSError:
                break
            if len(data) < 12:
                continue
            qname, end_idx = parse_qname(data, 12)
            if end_idx + 4 > len(data):
                continue
            question_raw = data[12 : end_idx + 4]
            # Drop q1-drop.* silently so it remains pending until ares_cancel();
            # Answer q2-live.* with A 1.2.3.4 (preserving exact wire-case question for DNS 0x20).
            if qname.lower() == "q2-live.example.com":
                txid = data[:2]
                flags = struct.pack("!H", 0x8180)  # Standard query response, no error
                counts = struct.pack("!HHHH", 1, 1, 0, 0)
                answer = (
                    b"\xc0\x0c"  # pointer to qname at offset 12
                    + struct.pack("!HHIH", 1, 1, 60, 4)  # A, IN, TTL=60, RDLEN=4
                    + socket.inet_aton("1.2.3.4")
                )
                s.sendto(txid + flags + counts + question_raw + answer, addr)

    t = threading.Thread(target=serve, daemon=True)
    t.start()
    try:
        with open(stdout_path, "wb") as fout, open(stderr_path, "wb") as ferr:
            p = subprocess.run(cmd, stdout=fout, stderr=ferr, timeout=30)
            return p.returncode
    finally:
        stop_event.set()
        t.join(timeout=1.0)
        s.close()


if __name__ == "__main__":
    mode = sys.argv[1]
    port = int(sys.argv[2])
    stdout_path = sys.argv[3]
    stderr_path = sys.argv[4]
    cmd = sys.argv[5:]
    if mode == "sink":
        sys.exit(run_with_quiet_sink(port, cmd, stdout_path, stderr_path))
    elif mode == "dnsmock":
        sys.exit(run_with_dns_mock(port, cmd, stdout_path, stderr_path))
    else:
        raise ValueError(f"Unknown mode: {mode}")
