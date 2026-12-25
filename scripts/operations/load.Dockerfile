FROM golang:1.25.5-alpine3.23 AS build
COPY load.go /src/load.go
RUN CGO_ENABLED=0 go build -trimpath -o /client /src/load.go

FROM scratch
COPY --from=build /client /client
USER 65532:65532
ENV PF_IN_CLUSTER=true
ENTRYPOINT ["/client"]
