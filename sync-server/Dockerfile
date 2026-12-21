# ftube server: built from source here, so an install needs nothing but Docker.
# Alpine for root certificates (the server calls TMDb over HTTPS) and ffmpeg (MKV torrents
# are repackaged as HLS for the browser; see remux.go).
FROM golang:1.22-alpine AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY *.go ./
COPY web ./web
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /ftube-sync .

FROM alpine:3
RUN apk add --no-cache ca-certificates ffmpeg
COPY --from=build /ftube-sync /ftube-sync
USER 65534:65534
ENV FTUBE_SYNC_ADDR=:3100 FTUBE_SYNC_DATA=/data
EXPOSE 3100
ENTRYPOINT ["/ftube-sync"]
