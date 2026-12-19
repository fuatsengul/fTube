# The binary is built outside the image (deploy.sh cross-compiles it), so the small home server
# never has to pull a Go toolchain. To build by hand:
#   CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags="-s -w" -o ftube-sync .
# Alpine for root certificates (the server calls TMDb over HTTPS) and ffmpeg (MKV torrents
# are repackaged as HLS for the browser; see remux.go).
FROM alpine:3
RUN apk add --no-cache ca-certificates ffmpeg
COPY ftube-sync /ftube-sync
USER 65534:65534
ENV FTUBE_SYNC_ADDR=:3100 FTUBE_SYNC_DATA=/data
EXPOSE 3100
ENTRYPOINT ["/ftube-sync"]
