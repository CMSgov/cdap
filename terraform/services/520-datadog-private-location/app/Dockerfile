FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS builder

WORKDIR /build

USER root

RUN dnf install -y python3.15 python3.15-pip \
    && dnf clean all \
    && python3.15 -m pip install --no-cache-dir boto3

COPY entrypoint.py /build/entrypoint.py
RUN chmod +x /build/entrypoint.py
RUN python3.15 /build/entrypoint.py

#ENTRYPOINT ["python", "/app/entrypoint.py"]

FROM --platform=linux/amd64 datadog/synthetics-private-location-worker:1.68.0

WORKDIR /app

USER root

RUN mkdir -p /etc/datadog/certs
COPY --from=builder /build/ /etc/datadog/certs/
RUN chown -R dog:dog /etc/datadog

ENV DATADOG_WORKER_ENABLE_STATUS_PROBES=true
ENV DATADOG_ENABLE_DEFAULT_BLOCKED_IP_RANGES=true

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]
