# dvcapture-go
Go package in development for capturing native DV and HDV over FireWire without re-encoding. The initial target is Windows 10/11 on AMD64 with `CGO_ENABLED=0`.

The [Phase 0 runbook](docs/phase-0.md) includes a Windows preflight script and steps for verifying native DirectShow pins and making reference captures with a connected camera or deck.

See the [implementation concept](docs/dvcapture-go-implementation-concept-v1.0.md) for the planned API and capture architecture.
