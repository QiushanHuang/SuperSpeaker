import http.server
import pathlib
import subprocess
import sys
import tempfile
import threading
import time
from xml.etree import ElementTree


class Receiver(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        action = self.headers["SOAPACTION"].rstrip('"').rsplit("#", 1)[-1]
        body = ElementTree.fromstring(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.commands.append(action)
        if self.path == "/redirect":
            self.send_response(307)
            self.send_header("Location", "/control")
            self.end_headers()
            return
        fields = ""
        if action == "SetAVTransportURI":
            uri = body.findtext(".//CurrentURI")
            self.server.uri = uri
            if uri.endswith("/cancelled"):
                (self.server.markers / "set-uri-received").touch()
                deadline = time.monotonic() + 2.5
                while not (self.server.markers / "release-set-uri").exists() and time.monotonic() < deadline:
                    time.sleep(0.01)
        elif action == "GetMediaInfo":
            fields = f"<CurrentURI>{self.server.uri}</CurrentURI>"
        elif action == "GetTransportInfo":
            if self.server.commands.count(action) == 2:
                (self.server.markers / "probe-received").touch()
                deadline = time.monotonic() + 1.7
                while not (self.server.markers / "release-probe").exists() and time.monotonic() < deadline:
                    time.sleep(0.01)
                self.server.cancelled_while_waiting = (self.server.markers / "release-probe").exists()
                return
            fields = "<CurrentTransportState>PLAYING</CurrentTransportState>"
            if self.server.commands.count(action) == 4:
                fields += "<CurrentTransportStatus>ERROR_OCCURRED</CurrentTransportStatus>"
        elif action == "SetVolume":
            assert body.findtext(".//Channel") == "Master"
            self.server.level = int(body.findtext(".//DesiredVolume"))
        elif action == "GetVolume":
            assert body.findtext(".//Channel") == "Master"
            level = self.server.level if self.server.commands.count(action) == 1 else 102
            fields = f"<CurrentVolume>{level}</CurrentVolume>"
        reply = f"<Reply>{fields}</Reply>".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/xml")
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as markers, http.server.HTTPServer(("127.0.0.1", 0), Receiver) as endpoint:
        endpoint.markers = pathlib.Path(markers)
        endpoint.uri = ""
        endpoint.commands = []
        endpoint.cancelled_while_waiting = False
        worker = threading.Thread(target=endpoint.serve_forever, daemon=True)
        worker.start()
        try:
            subprocess.run(
                [sys.argv[1], f"http://127.0.0.1:{endpoint.server_port}/control", markers],
                check=True, timeout=10,
            )
        finally:
            endpoint.shutdown()
            worker.join()
        assert endpoint.commands == [
            "SetAVTransportURI", "GetMediaInfo",
            "SetAVTransportURI", "Play", "GetMediaInfo", "Stop",
            "GetTransportInfo", "SetVolume", "GetVolume", "GetVolume",
            "GetTransportInfo", "GetTransportInfo", "GetTransportInfo", "GetTransportInfo",
        ], endpoint.commands
        assert endpoint.cancelled_while_waiting, "Cancellation waited for the stalled read to finish"
    print("DLNA loopback: command ownership, volume readback, stalled read cancellation, fresh session, redirects")
