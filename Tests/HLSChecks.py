import http.client
import http.server
import math
import pathlib
import select
import socket
import struct
import subprocess
import sys
import threading
import time
import urllib.parse


class Upload(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def handle(self):
        try:
            super().handle()
        except (ConnectionResetError, BrokenPipeError):
            # FFmpeg may exit with a final HTTP response unread. The checks
            # below independently verify every playlist and segment body.
            if self.client_address not in self.server.peers:
                raise

    def do_PUT(self):
        if self.headers.get("Transfer-Encoding") == "chunked":
            chunks = []
            while True:
                length = int(self.rfile.readline().split(b";", 1)[0].strip(), 16)
                if not length:
                    self.rfile.readline()
                    break
                chunks.append(self.rfile.read(length))
                self.rfile.read(2)
            body = b"".join(chunks)
        else:
            body = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.uploads.append((self.path, body))
        self.server.peers.add(self.client_address)
        self.send_response(201)
        self.send_header("Content-Length", "0")
        self.end_headers()


def upload_check(encoder, persistent):
    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Upload) as endpoint:
        endpoint.uploads = []
        endpoint.peers = set()
        thread = threading.Thread(target=endpoint.serve_forever, daemon=True)
        thread.start()
        try:
            target = f"http://127.0.0.1:{endpoint.server_port}/"
            stereo = b"".join(
                struct.pack("<hh", sample, sample)
                for index in range(44_100 * 8)
                for sample in (int(2000 * math.sin(index * math.tau * 440 / 44_100)),)
            )
            subprocess.run(
                [
                    str(encoder), "-hide_banner", "-loglevel", "error", "-f", "s16le",
                    "-ar", "44100", "-ac", "2", "-probesize", "4096", "-analyzeduration", "0",
                    "-i", "pipe:0", "-map", "0:a", "-c:a", "aac", "-b:a", "96k",
                    "-f", "hls", "-hls_time", "1", "-hls_list_size", "5",
                    "-hls_flags", "omit_endlist+independent_segments", "-method", "PUT",
                    "-http_persistent", str(int(persistent)), "-hls_segment_filename", target + "piece%06d.ts",
                    target + "live.m3u8",
                ],
                input=stereo, check=True, timeout=20,
            )
        finally:
            endpoint.shutdown()
            thread.join()

    playlists = [body for path, body in endpoint.uploads if path == "/live.m3u8"]
    segments = {path.removeprefix("/"): body for path, body in endpoint.uploads if path.endswith(".ts")}
    assert len(playlists) >= 7 and len(segments) >= 7, "HLS segments or playlist updates failed"
    manifest = playlists[-1].decode("utf-8").splitlines()
    assert manifest[0] == "#EXTM3U" and "#EXT-X-ENDLIST" not in manifest
    sequence = next(int(entry.split(":")[1]) for entry in manifest if entry.startswith("#EXT-X-MEDIA-SEQUENCE"))
    assert sequence >= 2, "Playlist does not advance through the sliding window"
    listed = [entry for entry in manifest if not entry.startswith("#")]
    assert len(listed) == 5 and all(name in segments for name in listed)
    for name in listed:
        body = segments[name]
        assert len(body) > 188 and len(body) % 188 == 0
        assert all(sync == 0x47 for sync in body[::188]), f"Invalid MPEG-TS packets in {name}"
    print(f"HLS persistent={persistent}: {len(segments)} segments, {len(playlists)} playlists, "
          f"sequence {sequence}, {len(endpoint.peers)} TCP connections")
    return len(endpoint.peers), segments, manifest


def loopback(encoder, backend):
    with subprocess.Popen([backend, "--hls", str(encoder)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          text=True, bufsize=1) as process:
        def command(value=None, timeout=3):
            if value is not None:
                process.stdin.write(value + "\n")
                process.stdin.flush()
            assert select.select([process.stdout], [], [], timeout)[0], "Swift HLS command timed out"
            response = process.stdout.readline().strip()
            assert response, "Swift HLS server quit before responding"
            return response

        try:
            url = urllib.parse.urlsplit(command(timeout=18))
            assert url.hostname == "127.0.0.1"
            client = http.client.HTTPConnection(url.hostname, url.port, timeout=3)

            def request(path, method="GET", headers=None, status=200):
                client.request(method, path, headers=headers or {})
                reply = client.getresponse()
                data = reply.read()
                assert reply.status == status, (path, reply.status, data[:48])
                return data, reply.headers

            def playlist():
                data, _ = request(url.path)
                manifest = data.decode("utf-8").splitlines()
                assert manifest[0] == "#EXTM3U"
                return [urllib.parse.urljoin(url.path, line) for line in manifest if not line.startswith("#")]

            current = playlist()
            assert 3 <= len(current) <= 5
            sock = client.sock
            assert sock is not None
            body, headers = request(current[-1], method="HEAD")
            assert not body and int(headers["Content-Length"]) > 188
            assert "delivering=false" in command("status"), "HEAD was counted as playback"
            part, headers = request(current[-1], headers={"Range": "bytes=0-187"}, status=206)
            assert part[0] == 0x47 and len(part) == 188 and headers["Content-Range"].startswith("bytes 0-187/")
            data, _ = request(current[-1])
            assert data[:188] == part and all(byte == 0x47 for byte in data[::188])
            assert client.sock is sock, "TV playback unexpectedly reopened a TCP connection"
            assert "delivering=true" in command("status")
            request(current[-1], headers={"Range": "bytes=999999-"}, status=416)
            request("/unrelated/live.m3u8", status=404)
            # Let both production and delivery expire. The same encoder must
            # remain blocked on PCM, then resume publishing on the same URL.
            with socket.create_connection((url.hostname, url.port), timeout=3) as stalled:
                stalled.sendall(b"GET /partial HTTP/1.1\r\n")
                time.sleep(11)
                try:
                    assert stalled.recv(1) == b"", "Idle, incomplete TV request remained open"
                except ConnectionResetError:
                    pass
            assert command("status") == "producing=false delivering=false"
            command("feed")
            for _ in range(40):
                updated = playlist()
                if updated[-1] > current[-1]:
                    break
                time.sleep(0.1)
            assert updated[-1] > current[-1], "Paused encoder did not resume"
            request(current[-1])
            assert "delivering=false" in command("status"), "A stale segment renewed delivery"
            request(updated[-1])
            assert command("status") == "producing=true delivering=true"
            client.close()
            process.stdin.write("stop\n")
            process.stdin.flush()
            assert process.wait(timeout=4) == 0
        finally:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=4)
    print("Swift HLS: real encoder, persistent HEAD/GET/range, private URL, stalled client timeout, "
          "11 s pause, resume, stale reads, stop")


def main():
    encoder = pathlib.Path(sys.argv[1]).resolve()
    old, baseline, manifest = upload_check(encoder, False)
    new, candidate, latest = upload_check(encoder, True)
    assert baseline == candidate and manifest == latest, "Persistent HTTP changed HLS output"
    assert new <= 2 and new < old, "FFmpeg did not reuse the media and playlist connections"
    if len(sys.argv) > 2:
        loopback(encoder, sys.argv[2])


if __name__ == "__main__":
    main()
