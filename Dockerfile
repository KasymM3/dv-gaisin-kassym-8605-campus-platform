# syntax=docker/dockerfile:1
FROM python:3.12-alpine3.25 AS python-base

# --- build stage: install dependencies into a virtualenv ---
FROM python-base AS build
WORKDIR /build
# ClickHouse's lz4 dependency needs a compiler on Alpine.
RUN apk add --no-cache build-base
RUN python -m venv /venv
COPY requirements.txt .
RUN --mount=type=cache,target=/root/.cache/pip /venv/bin/pip install -r requirements.txt

# --- runtime stage: only the venv + the app, running as non-root ---
FROM python-base
# Apply the latest package fixes for the base image.
RUN apk upgrade --no-cache
ENV PATH="/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
RUN adduser -D -u 10001 app
WORKDIR /app
COPY --from=build /venv /venv
COPY --chmod=u=rwX,go=rX app ./app
RUN mkdir -p /app/data/uploads && chown -R app:app /app/data
USER app
EXPOSE 8000
HEALTHCHECK --interval=15s --timeout=3s --start-period=20s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)" || exit 1
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--timeout-graceful-shutdown", "10"]
