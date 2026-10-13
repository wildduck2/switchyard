# checkpoint 2: the Dockerfile from "Containerize the API", and the image
cd /home/learner/lab/m12
[ -f api/Dockerfile ] || cat > api/Dockerfile <<'EOF'
FROM python:3.12-alpine
LABEL org.opencontainers.image.title="capstone-api" \
      org.opencontainers.image.version="1.0.0"
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1
RUN adduser -D -H -u 10001 app
WORKDIR /app
COPY app.py .
USER 10001
EXPOSE 8000
HEALTHCHECK --interval=10s --timeout=3s --start-period=10s --start-interval=1s \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/healthz', timeout=2)"]
CMD ["python", "app.py"]
EOF
docker image inspect capstone/api:1.0.0 >/dev/null 2>&1 || docker build -q -t capstone/api:1.0.0 api >/dev/null
