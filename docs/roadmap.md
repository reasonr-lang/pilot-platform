# Pilot roadmap

| | |
|---|---|
| **Purpose** | The plan of the pilot: rewriting a real application in ReasonR. The framework roadmap is in the [compiler](https://github.com/reasonr-lang/reasonr-compiler/blob/main/docs/roadmap.md); the items here keep their framework numbers |
| **Updated** | 2026-12-12 |

The pilot repositories (`pilot-model`, `pilot-integrations`, `pilot-ui`, `pilot-platform`) start as the taxi example split by access and work end to end from day one; the pilot replaces the model.

## Items

13. **Pilot** — *done* (release 0.7.3, 2026-12-09): rewrite a real application in ReasonR by product engineers and an agent. The metrics of the former stage 9: the share of logic in ReasonR, the time from a requirement to production, defects.
    1. **A showcase of the language and the engine** — *done* (after the authentication plan 0035). The pilot may be incomplete, but it shows as much as it can:
       - repeated CRUD is trimmed: reference data, tags, schedules, part of messaging and telephony;
       - the features it does not show yet go where the project needs them: projections for the ride report, `forget` for deleting a rider's account, the inner entity `Job.Offer`, Corporate's booking API under the API contract, a feature flag;
       - the native modules H3 and Earth move into the pilot's repository `pilot-geo`, with a feature that uses them: the driver approaching and arriving by distance, a detour check, the car's heading on the map.

After the pilot the framework continues with its own roadmap: the documentation (with the pilot's own, in English), the release automation, delivery and the mobile apps, done (framework roadmap §1). Adoption (training, process knowledge tests, docs and videos from tests, a help bot) went back to the framework roadmap on 2026-12-12, done too (§1).
