# Pilot: platform

The engine developers' part: own engine adapters, the engine build and the image the model runs in. The model ([pilot-model](https://github.com/reasonr-lang/pilot-model)) and the UI part ([pilot-ui](https://github.com/reasonr-lang/pilot-ui)) are read, not edited: the platform is built from their versions (`MODEL` and `UI` in the Makefile), which `make deps` checks out into `.deps/`; `PILOT_MODEL` and `PILOT_UI` take checkouts of them instead.

The pilot roadmap — [docs/roadmap.md](docs/roadmap.md).

| What | Where |
|---|---|
| Own `webhook` bus: model events and notifications as POST to an analytics service, CloudEvents 1.0; a plugin of the contract alone (`github.com/reasonr-lang/reasonr-engine/port`) | `src/engine/webhook/` |
| The engine: the standard server with the stateless kind, PostgreSQL, Vault and `webhook`, built from a manifest by `reasonr-build` | `src/engine/components.yaml` |
| Production configuration: PostgreSQL, the bus, integrations, the UI build, OIDC | `engine.yaml` |
| Model debug environment (`reasonr dev`): PostgreSQL and the engine in test mode with fakes and the UI build; in the image at `/etc/reasonr/dev/` | `compose.dev.yaml`, `engine.dev.yaml` |
| The `fareline-engine` image: the engine, the UI build of pilot-ui, configurations | `src/Dockerfile` |

```sh
make tools deps ui   # reasonr, reasonrd, reasonr-build; the model and the UI of the pinned versions; the UI build (.deps/pilot-ui/web/dist)
cd src/engine
reasonr-build -f components.yaml -o fareline-engine   # the engine from its manifest (or the reasonr-builder image)
./fareline-engine check --config ../../engine.yaml ../../.deps/pilot-model/src   # configuration against the model
cd ../..
make check           # gofmt, vet, staticcheck; the adapter and the engine built by reasonr-build (with REASONR_TEST_POSTGRES, the debug environment too)
make images          # fareline-engine:0.7.11 from the released modules and the UI build of pilot-ui
```

Product engineers get the image, not this directory: the model names it in `reasonr.yaml`, and `reasonr test` and `reasonr dev` run the model in it (the [pilot-model README](https://github.com/reasonr-lang/pilot-model#readme)). `reasonr dev` takes `/etc/reasonr/dev/compose.yaml` from the image and starts it with `REASONR_IMAGE` (the image), `REASONR_MODEL` (model sources), `REASONR_ARGS` (`reasonrd dev` flags) and `REASONR_PORT` (host port, 8080 by default). The engine test checks `engine.dev.yaml` and, with `REASONR_TEST_POSTGRES`, runs the engine on it: data in the database survives rebuilds when the model changes. The live board's load test (`TestLiveBoard`) keeps a hundred subscribers on the dispatch board's live query while rides are booked five a second, and reports how soon each ride reaches every board; `FARELINE_ENGINE` runs it on another engine binary, `REASONR_TEST_POSTGRES` on PostgreSQL, `FARELINE_CONFIG` on the engine and stores of a file (another engine kind, with a binary that has it). The model's own load tests are its `*.perf.rr` (`reasonrd perf load`).

The module `src/engine` requires only the contract of plugins (`github.com/reasonr-lang/reasonr-engine/port`): the engine, the stateless kind and the adapters are versions in the manifest, the `@tycheg/reasonr-*` packages of the UI build come from npm. A release of the platform is a tag `vX.Y.Z` and the image of that version; a new version of a pilot part is `MODEL` or `UI` in the Makefile.
