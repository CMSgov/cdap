# Use the official, secure Amazon Linux 2023 minimal image from AWS ECR
FROM public.ecr.aws/amazonlinux/amazonlinux:2023.12.20261112.0-minimal

# Set environment variables
ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1

# Install Python 3, Pip, and clean the cache to keep the layer small
RUN dnf update -y && \
    dnf install -y python3.12 python3.12-pip shadow-utils && \
    dnf clean all

# Establish working directory
WORKDIR /app

# Copy and install requirements separately to leverage Docker layer caching
COPY src/ops/containers/e2e .

RUN pip3.12 install --require-hashes --only-binary :all: -r requirements.txt && \
    groupadd -g 1000 ren && \
    adduser -g 1000 -u 1000 ren

USER ren

# Specify the command to run your app
CMD ["python3.12", "/app/e2e.py", "--env", "config-container.json"]
