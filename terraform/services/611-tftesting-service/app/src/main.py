import os
import time
import socket
import logging
import threading
import urllib.request
import urllib.error
import json

from http.server import HTTPServer, BaseHTTPRequestHandler

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

DD_SERVICE = os.environ.get("DD_SERVICE", "tftesting")
DD_ENV     = os.environ.get("DD_ENV", "test")
DD_VERSION = os.environ.get("DD_VERSION", "unknown")

DOWNSTREAM_URL = os.environ.get("DOWNSTREAM_URL", "")
EFS_MOUNT_PATH = os.environ.get("EFS_MOUNT_PATH", "")
EMIT_INTERVAL  = int(os.environ.get("EMIT_INTERVAL_SECONDS", 30))
CONTENT_TYPE_JSON = "application/json"

def wait_for_datadog_agent(host="localhost", port=8126, timeout=60, interval=2):
    start = time.time()
    while time.time() - start < timeout:
        try:
            with socket.create_connection((host, port), timeout=2):
                logger.info(f"Datadog agent ready at {host}:{port}")
                return True
        except OSError:
            logger.warning(f"Datadog agent not ready, retrying in {interval}s...")
            time.sleep(interval)
    logger.warning("Datadog agent did not become ready in time — traces may be dropped.")
    return False


wait_for_datadog_agent()

from datadog import initialize, statsd

initialize(
    statsd_host=os.environ.get("DD_AGENT_HOST", "localhost"),
    statsd_port=int(os.environ.get("DD_DOGSTATSD_PORT", 8125)),
)

os.environ.setdefault("DD_TRACE_AGENT_URL", "http://localhost:8126")

import ddtrace.auto
from ddtrace import tracer
from ddtrace.propagation.http import HTTPPropagator

class HealthHandler(BaseHTTPRequestHandler):
    def _respond(self, status: int, body: bytes, content_type: str = "text/plain"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._respond(200, b"OK")

        elif self.path == "/ping":
            body = f"pong from {DD_SERVICE} env={DD_ENV} version={DD_VERSION}".encode()
            self._respond(200, body)

        elif self.path == "/integration-test":
            if not DOWNSTREAM_URL:
                body = b'{"error": "DOWNSTREAM_URL not configured"}'
                self._respond(503, body, CONTENT_TYPE_JSON)
                return

            with tracer.trace("integration-test.call", service=DD_SERVICE, resource=DOWNSTREAM_URL) as span:
                span.set_tag("downstream.url", DOWNSTREAM_URL)
                try:
                    req = urllib.request.Request(DOWNSTREAM_URL)
                    headers = {}
                    HTTPPropagator.inject(span.context, headers)
                    for key, value in headers.items():
                        req.add_header(key, value)

                    with urllib.request.urlopen(req, timeout=5) as resp:
                        resp_body = resp.read().decode()
                        span.set_tag("downstream.status", resp.status)
                        result = {"status": "ok", "response": resp_body}
                        self._respond(200, json.dumps(result).encode(), CONTENT_TYPE_JSON)

                except Exception as e:
                    span.set_tag("error", True)
                    span.set_tag("error.message", str(e))
                    result = {"status": "error", "error": str(e)}
                    self._respond(502, json.dumps(result).encode(), CONTENT_TYPE_JSON)

        elif self.path == "/efs-test":
            if not EFS_MOUNT_PATH:
                body = b'{"error": "EFS_MOUNT_PATH not configured"}'
                self._respond(503, body, CONTENT_TYPE_JSON)
                return

            try:
                result = efs_write_test()
                self._respond(200, json.dumps(result).encode(), CONTENT_TYPE_JSON)
            except Exception as e:
                result = {"status": "error", "error": str(e)}
                self._respond(500, json.dumps(result).encode(), CONTENT_TYPE_JSON)
        else:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

    def log_message(self, format, *args):
        pass

def start_health_server(port: int = 8080):
    server = HTTPServer(("0.0.0.0", port), HealthHandler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    logger.info(f"Health server listening on port {port}")


def emit_metric(metric_name: str, value: float, tags: list[str] = None):
    tags = tags or []
    statsd.gauge(metric_name, value, tags=tags)
    logger.info(f"Emitted metric: {metric_name}={value} tags={tags}")


def efs_write_test() -> dict:
    """Write a file to the EFS mount, read it back, then remove it.

    Proves the task can reach the mount target, that IAM and the access point
    allow writes, and that the data round trips. The file is removed so repeated
    checks do not fill the file system.
    """
    if not EFS_MOUNT_PATH:
        raise RuntimeError("EFS_MOUNT_PATH not configured")

    filename = f"{socket.gethostname()}-{int(time.time())}.txt"
    file_path = os.path.join(EFS_MOUNT_PATH, filename)
    content = f"{DD_SERVICE} {DD_ENV} {DD_VERSION} {time.time()}"

    with open(file_path, "w") as f:
        f.write(content)

    with open(file_path) as f:
        read_back = f.read()

    os.remove(file_path)

    if read_back != content:
        raise RuntimeError("EFS read back did not match what was written")

    return {
        "status": "ok",
        "mount_path": EFS_MOUNT_PATH,
        "file": filename,
        "bytes": len(content),
        "entries": len(os.listdir(EFS_MOUNT_PATH)),
    }


def check_efs():
    """Run the EFS write test and report the result as a metric."""
    if not EFS_MOUNT_PATH:
        return

    with tracer.trace("efs-test.write", service=DD_SERVICE, resource=EFS_MOUNT_PATH) as span:
        span.set_tag("efs.mount_path", EFS_MOUNT_PATH)
        try:
            result = efs_write_test()
            logger.info(f"EFS write test succeeded: {result}")
            emit_metric(
                "cdap.efs_test.write",
                value=1.0,
                tags=[
                    f"env:{DD_ENV}",
                    f"service:{DD_SERVICE}",
                    "status:success",
                ],
            )
        except Exception as e:
            span.set_tag("error", True)
            span.set_tag("error.message", str(e))
            logger.exception(f"EFS write test failed: {e}")
            emit_metric(
                "cdap.efs_test.write",
                value=0.0,
                tags=[
                    f"env:{DD_ENV}",
                    f"service:{DD_SERVICE}",
                    "status:failure",
                ],
            )


def call_downstream():
    """Call Service B over Service Connect and trace the request."""
    if not DOWNSTREAM_URL:
        return

    with tracer.trace("service-connect.call", service=DD_SERVICE, resource=DOWNSTREAM_URL) as span:
        span.set_tag("downstream.url", DOWNSTREAM_URL)
        span.set_tag("env", DD_ENV)
        try:
            req = urllib.request.Request(DOWNSTREAM_URL)

            headers = {}
            HTTPPropagator.inject(span.context, headers)
            for key, value in headers.items():
                req.add_header(key, value)

            with urllib.request.urlopen(req, timeout=5) as resp:
                body = resp.read().decode()
                span.set_tag("downstream.status", resp.status)
                span.set_tag("downstream.response", body)
                logger.info(f"Service Connect call succeeded: {body}")
                emit_metric(
                    "cdap.service_connect.call",
                    value=1.0,
                    tags=[
                        f"env:{DD_ENV}",
                        f"service:{DD_SERVICE}",
                        "status:success",
                    ],
                )
        except Exception as e:
            span.set_tag("error", True)
            span.set_tag("error.message", str(e))
            logger.exception(f"Service Connect call failed: {e}")
            emit_metric(
                "cdap.service_connect.call",
                value=0.0,
                tags=[
                    f"env:{DD_ENV}",
                    f"service:{DD_SERVICE}",
                    "status:failure",
                ],
            )


def run_trace_example():
    with tracer.trace("apm-test.operation", service=DD_SERVICE, resource="test-run") as span:
        span.set_tag("env",     DD_ENV)
        span.set_tag("version", DD_VERSION)
        logger.info(f"Running APM trace — service={DD_SERVICE} env={DD_ENV} version={DD_VERSION}")
        time.sleep(0.1)
        emit_metric(
            "cdap.apm_test.synthetic_value",
            value=42.0,
            tags=[
                f"env:{DD_ENV}",
                f"service:{DD_SERVICE}",
                f"version:{DD_VERSION}",
            ],
        )

        # If this is Service A, call Service B over Service Connect
        call_downstream()

        # If an EFS volume is mounted, prove it is writable
        check_efs()

        logger.info("Trace complete.")


if __name__ == "__main__":
    logger.info(f"Starting {DD_SERVICE} — env={DD_ENV} version={DD_VERSION} interval={EMIT_INTERVAL}s")

    start_health_server()

    while True:
        try:
            run_trace_example()
        except Exception as e:
            logger.exception(f"Error during trace/metric emission: {e}")
        time.sleep(EMIT_INTERVAL)
