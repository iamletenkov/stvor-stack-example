ARG PYTHON_IMAGE=python:3.14-slim@sha256:22eafb370920ad8b429e0aec3fff433e0669968519f5d60469d83729c138b28b
FROM ${PYTHON_IMAGE} AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends postgresql-client \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY server.py /app/
ARG DEMO_VERSION=0.0.0-dev
ENV DEMO_VERSION=${DEMO_VERSION} PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1
USER 10001:10001
EXPOSE 8080
CMD ["python", "/app/server.py"]

FROM runtime AS test
COPY test_server.py /app/
RUN --network=none python -m unittest -v
