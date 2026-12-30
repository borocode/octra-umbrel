import http.server
import socketserver
import json
import urllib.request
import urllib.error
import os
import sys

PORT = 8080
DIRECTORY = os.path.dirname(os.path.abspath(__file__))
DAEMON_RPC = "http://127.0.0.1:%s" % os.environ.get("OCTRA_API_PORT", "8081")
STATUS_FILE = os.environ.get("OCTRA_STATUS_FILE", "/var/lib/octra/umbrel-status.json")

def read_local_status():
    try:
        with open(STATUS_FILE, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:
        return {}

def query_daemon():
    last_error = None
    for path in ("/status", "/"):
        try:
            with urllib.request.urlopen(f"{DAEMON_RPC}{path}", timeout=1) as resp:
                return json.loads(resp.read().decode("utf-8")), None
        except Exception as exc:
            last_error = exc
    return None, last_error

class OctraDashboardHandler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=DIRECTORY, **kwargs)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

    def do_GET(self):
        if self.path == "/api/status":
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Cache-Control", "no-cache, no-store, must-revalidate")
            self.end_headers()

            local = read_local_status()
            node_status = {
                "status": local.get("status", "online"),
                "detail": local.get("detail", ""),
                "role": os.environ.get("NODE_ROLE", "observer"),
                "node_name": os.environ.get("NODE_NAME", "umbrel-octra-node"),
                "network": "Octra Mainnet",
                "chain_id": "octra-mainnet",
                "p2p_port": 9000,
                "consensus_port": 19000,
                "api_port": int(os.environ.get("OCTRA_API_PORT", "8081")),
                "data_dir": os.environ.get("OCTRA_DATA_DIR", "/var/lib/octra/data"),
            }
            if local:
                node_status.update({k: v for k, v in local.items() if k not in ("status",)})
                node_status["bootstrap_status"] = local.get("status")

            daemon_data, error = query_daemon()
            if daemon_data is not None:
                node_status.update(daemon_data)
                node_status["status"] = daemon_data.get("status", "running")
            else:
                node_status["status"] = local.get("status", "connecting")
                if error is not None:
                    node_status["error"] = str(error)

            self.wfile.write(json.dumps(node_status).encode("utf-8"))
            return

        super().do_GET()

if __name__ == "__main__":
    sys.stdout.reconfigure(encoding='utf-8')
    with socketserver.TCPServer(("", PORT), OctraDashboardHandler) as httpd:
        print(f"Octra Dashboard Gateway running on http://0.0.0.0:{PORT}")
        httpd.serve_forever()
