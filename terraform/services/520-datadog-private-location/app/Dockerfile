FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS builder

USER root

RUN dnf install -y python3.15 python3.15-pip \
    && dnf clean all

WORKDIR /app
COPY requirements.txt .

RUN python3.15 -m pip install --no-cache-dir --target=/app/deps -r requirements.txt

COPY entrypoint.py .

COPY tests/ ./tests/

FROM public.ecr.aws/amazonlinux/amazonlinux:2023 AS pyroot

# Install python in rootfs
RUN dnf install -y \
    --forcearch=x86_64 \
    --installroot=/rootfs \
    --releasever=latest \
    --setopt=install_weak_deps=False \
    --setopt=tsflags=noscripts \
    python3.15 python3.15-pip && \
    dnf clean all --installroot=/rootfs

RUN printf '#!/bin/sh\nexport PYTHONHOME=/opt/al2023/usr\nexec /opt/al2023/lib64/ld-linux-x86-64.so.2 --library-path /opt/al2023/lib64:/opt/al2023/usr/lib64 /opt/al2023/usr/bin/python3.15 "$@"\n' > /tmp/python && \
    chmod 755 /tmp/python

FROM --platform=linux/amd64 datadog/synthetics-private-location-worker:1.68.0 AS final

WORKDIR /app

USER root

# Copy rootfs
COPY --from=pyroot /rootfs/usr /opt/al2023/usr
COPY --from=pyroot /rootfs/lib64 /opt/al2023/lib64
COPY --from=pyroot /tmp/python /usr/local/bin/python

# Copy files from builder
COPY --from=builder --chown=dog:dog /app/deps ./deps
COPY --from=builder --chown=dog:dog /app/entrypoint.py /etc/datadog/certs/
COPY --from=builder --chown=dog:dog /app/tests ./tests/

RUN printf '#!/bin/sh\nexec /opt/al2023/lib64/ld-linux-x86-64.so.2 --library-path /opt/al2023/lib64:/opt/al2023/usr/lib64 /opt/al2023/usr/bin/python3.15 "$@"\n' > /usr/local/bin/python && \
    chmod +x /usr/local/bin/python

ENV PYTHONPATH="/app/deps"
ENV DATADOG_WORKER_ENABLE_STATUS_PROBES=true
ENV DATADOG_ENABLE_DEFAULT_BLOCKED_IP_RANGES=true

USER dog

WORKDIR /etc/datadog/certs/
ENTRYPOINT ["python", "/etc/datadog/certs/entrypoint.py"]

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD ["wget", "-O", "/dev/null", "-q", "http://localhost:8080/liveness"]
