# syntax=docker/dockerfile:1
# Fareline platform image: the Fareline engine built from its manifest
# (engine/components.yaml) by reasonr-build from the released framework
# modules, the UI build of pilot-ui (build context `ui`: its web/
# directory at the pinned version, make deps) and the instructions of
# pilot-docs the assistant links (build context `instructions`). The model is not in the
# image: it is mounted as a volume. The build context is the platform
# directory (engine*.yaml at its root); make images runs:
#
#   docker build --build-context ui=.deps/pilot-ui/web --build-context instructions=.deps/pilot-docs/instructions -f src/Dockerfile -t fareline-engine:0.7.11 .
#   cd ../pilot-model && reasonr test && reasonr dev   # the model on this image (reasonr.yaml)
FROM scratch AS ui
FROM scratch AS instructions

FROM golang:1.27.4 AS build
ARG REASONR_BUILD=v0.7.11
RUN go install github.com/reasonr-lang/reasonr-engine/cmd/reasonr-build@${REASONR_BUILD}
WORKDIR /src/engine
COPY src/engine/ ./
RUN CGO_ENABLED=0 reasonr-build -f components.yaml -o /fareline-engine

FROM node:26.13.1 AS uibuild
WORKDIR /ui
COPY --from=ui / ./
RUN rm -rf node_modules dist && npm ci && npm run build

FROM gcr.io/distroless/static-debian13
COPY --from=build /fareline-engine /fareline-engine
COPY --from=uibuild /ui/dist /ui
COPY --from=instructions / /instructions
COPY engine.yaml /etc/fareline/
# Model debug environment: reasonr dev takes it from the image.
COPY compose.dev.yaml /etc/reasonr/dev/compose.yaml
COPY engine.dev.yaml /etc/reasonr/dev/engine.yaml
EXPOSE 8080
ENTRYPOINT ["/fareline-engine"]
