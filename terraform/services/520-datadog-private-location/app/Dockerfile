FROM datadog/synthetics-private-location-worker:latest

WORKDIR /app

FROM python:3.13-slim

RUN pip install --no-cache-dir boto3

COPY entrypoint.sh /app/entrypoint.py
RUN chmod +x /entrypoint.py
ENTRYPOINT ["/entrypoint.py"]

RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

EXPOSE 8080
