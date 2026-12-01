# syntax=docker/dockerfile:1
FROM golang:1.27.4-bookworm AS build
WORKDIR /workspace
COPY --from=shared go.mod go.sum ./dating-shared/
COPY go.mod go.sum ./app/
COPY cmd/kafka-init ./app/cmd/kafka-init/
RUN go work init ./app ./dating-shared && \
    go work edit -replace=github.com/99xiangqin/dating-shared@v0.1.0=./dating-shared
RUN CGO_ENABLED=0 go build -p=2 -trimpath -ldflags="-s -w" -o /out/kafka-init ./app/cmd/kafka-init

FROM scratch
COPY --from=build /out/kafka-init /kafka-init
USER 10001:10001
ENTRYPOINT ["/kafka-init"]
