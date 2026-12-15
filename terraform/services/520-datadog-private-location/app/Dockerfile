FROM --platform=linux/amd64 datadog/synthetics-private-location-worker:1.68.0

WORKDIR /app

FROM python:3.13-slim

RUN pip install --no-cache-dir boto3

RUN mkdir -p /etc/datadog/certs

COPY entrypoint.py /app/entrypoint.py
RUN chmod +x /app/entrypoint.py
ENTRYPOINT ["python", "/app/entrypoint.py"]

RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

ENV DATADOG_WORKER_ENABLE_STATUS_PROBES=true
ENV DATADOG_ENABLE_DEFAULT_BLOCKED_IP_RANGES=true

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]