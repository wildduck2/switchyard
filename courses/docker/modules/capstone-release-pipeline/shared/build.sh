# checkpoint 2: the Dockerfile and the Bake file from "Bake the release"
cd /home/learner/lab/release
[ -s app/Dockerfile ] || cat > app/Dockerfile <<'EOF'
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
ARG TARGETOS TARGETARCH VERSION=dev HEALTHY=true
WORKDIR /src
COPY go.mod main.go ./
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=$VERSION -X main.healthy=$HEALTHY" -o /status .

FROM scratch
COPY --from=build /status /status
USER 65532:65532
EXPOSE 8080
HEALTHCHECK --interval=5s --timeout=2s --start-period=5s --retries=2 CMD ["/status", "-check"]
ENTRYPOINT ["/status"]
EOF
[ -s docker-bake.hcl ] || cat > docker-bake.hcl <<'EOF'
variable "REGISTRY" {
  default = "127.0.0.1:5000"
}

variable "VERSION" {
  default = "1"
}

group "default" {
  targets = ["status"]
}

target "status" {
  context   = "app"
  platforms = ["linux/amd64", "linux/arm64"]
  args      = { VERSION = VERSION }
  tags      = ["${REGISTRY}/status:${VERSION}"]
  labels = {
    "org.opencontainers.image.title"   = "status"
    "org.opencontainers.image.version" = VERSION
  }
  attest = ["type=sbom", "type=provenance,mode=max"]
  output = ["type=registry"]
}

# the same image, built to fail its health check: a release that must not stay
target "broken" {
  inherits = ["status"]
  args     = { HEALTHY = "false" }
}
EOF
