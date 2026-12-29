FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS builder

USER root

# Install python in rootfs
RUN dnf install -y python3.15 python3.15-pip \
    && dnf clean all

WORKDIR /app
COPY requirements.txt .

RUN python3.15 -m pip install --no-cache-dir --target=/app/deps -r requirements.txt

COPY entrypoint.py .
COPY tests/ ./tests/

FROM builder AS testing

RUN python3.15 -m pip install --no-cache-dir pytest pytest-cov

ENV PYTHONPATH="/app/deps:/app"

FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS pyroot

RUN dnf install -y \
    --forcearch=x86_64 \
    --installroot=/rootfs \
    --releasever=latest \
    --setopt=install_weak_deps=False \
    --setopt=tsflags=noscripts \
    python3.15 python3.15-pip && \
    dnf clean all --installroot=/rootfs

RUN printf '%s\n' \
    '#!/bin/sh' \
    'export PYTHONHOME=/opt/al2023/usr' \
    'exec /opt/al2023/lib64/ld-linux-x86-64.so.2 \' \
    '  --library-path /opt/al2023/lib64:/opt/al2023/usr/lib64 \' \
    '  /opt/al2023/usr/bin/python3.15 "$@"' \
    > /tmp/python && \
    chmod 755 /tmp/python

# Empty directory only, so the RUN never needs x86 emulation in final
FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS certdir
RUN mkdir -p /certs && chmod 0700 /certs

FROM --platform=linux/amd64 datadog/synthetics-private-location-worker:1.68.0 AS final

USER root

# Python runtime
COPY --from=pyroot /rootfs/usr /opt/al2023/usr
COPY --from=pyroot /rootfs/lib64 /opt/al2023/lib64
COPY --from=pyroot /tmp/python /usr/local/bin/python

# Code: root-owned, so dog can run it but not modify it
COPY --from=builder --chown=root:root /app/deps /app/deps
COPY --from=builder --chown=root:root /app/entrypoint.py /app/entrypoint.py

# Empty cert directory dog can write to at runtime (no code lives here)
COPY --from=certdir --chown=dog:dog /certs /etc/datadog/certs

ENV PYTHONPATH="/app/deps"
ENV PYTHONDONTWRITEBYTECODE=1
ENV DATADOG_WORKER_ENABLE_STATUS_PROBES=true
ENV DATADOG_ENABLE_DEFAULT_BLOCKED_IP_RANGES=true

USER dog
WORKDIR /home/dog

ENTRYPOINT ["python", "/app/entrypoint.py"]

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]
