ARG PYTHON_VERSION=3.15

FROM public.ecr.aws/amazonlinux/amazonlinux:2023.12.20261219.0 AS builder

ARG PYTHON_VERSION

# Install python in rootfs
RUN dnf install -y "python${PYTHON_VERSION}" "python${PYTHON_VERSION}-pip" \
    && dnf clean all

WORKDIR /app
COPY requirements.txt .

RUN "python${PYTHON_VERSION}" -m pip install --no-cache-dir \
    --platform manylinux2014_x86_64 --only-binary=:all: \
    --target=/app/deps -r requirements.txt

COPY entrypoint.py .
COPY tests/ ./tests/

FROM builder AS testing

ARG PYTHON_VERSION

RUN "python${PYTHON_VERSION}" -m pip install --no-cache-dir pytest pytest-cov

ENV PYTHONPATH="/app/deps:/app"

FROM public.ecr.aws/amazonlinux/amazonlinux:2023.12.20261219.0 AS pyroot

ARG PYTHON_VERSION

RUN dnf install -y \
    --forcearch=x86_64 \
    --installroot=/rootfs \
    --releasever=latest \
    --setopt=install_weak_deps=False \
    --setopt=tsflags=noscripts \
    "python${PYTHON_VERSION}" "python${PYTHON_VERSION}-pip" && \
    dnf clean all --installroot=/rootfs

RUN printf '%s\n' \
    '#!/bin/sh' \
    'export PYTHONHOME=/opt/al2023/usr' \
    'exec /opt/al2023/lib64/ld-linux-x86-64.so.2 \' \
    '  --library-path /opt/al2023/lib64:/opt/al2023/usr/lib64 \' \
    "  /opt/al2023/usr/bin/python${PYTHON_VERSION} \"\$@\"" \
    > /tmp/python && \
    chmod 755 /tmp/python

RUN mkdir -p /datadog && chmod 0755 /datadog
RUN mkdir -p /certs && chmod 0755 /certs

FROM --platform=linux/amd64 datadog/synthetics-private-location-worker:1.68.0 AS final

# Python runtime
COPY --from=pyroot /rootfs/usr /opt/al2023/usr
COPY --from=pyroot /rootfs/lib64 /opt/al2023/lib64
COPY --from=pyroot /tmp/python /usr/local/bin/python

# Code: root-owned, so dog can run it but not modify it
COPY --from=builder --chown=root:root /app/deps /app/deps
COPY --chown=root:root entrypoint.py /app/entrypoint.py

# Empty cert directory dog can write to at runtime (no code lives here)
COPY --from=pyroot --chown=root:root /datadog /etc/datadog/
COPY --from=pyroot --chown=dog:dog /certs /etc/datadog/certs

ENV PYTHONPATH="/app/deps"
ENV PYTHONDONTWRITEBYTECODE=1
ENV DATADOG_WORKER_ENABLE_STATUS_PROBES=true
ENV DATADOG_ENABLE_DEFAULT_BLOCKED_IP_RANGES=true

WORKDIR /home/dog
USER dog

ENTRYPOINT ["/usr/local/bin/python", "/app/entrypoint.py"]

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]
