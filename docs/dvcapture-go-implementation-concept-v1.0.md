# dvcapture-go — Implementation Concept

**Version:** 1.0 · 2026-11-29  
**Target:** Windows 10/11, AMD64, Go 1.27 (project target), CGO_ENABLED=0  
**License:** MIT (retain applicable upstream notices)  
**Status:** Architecture specification for implementation with Codex; hardware validation pending.

## 1. Purpose and scope

Build a standalone, reusable Go package for native FireWire capture from DV and HDV tape devices under Windows. Use a custom in-process DirectShow renderer/sink written in Go (variant C). The package provides device discovery, transport control, native streaming, metadata and integrity diagnostics. It must be usable by a separate CLI, dvsplit or a GUI without importing any application code.

Capture means preserving every byte delivered by the negotiated native source pin, not decoding, transcoding, deinterlacing, rescaling, remuxing or repairing. The package cannot guarantee bit-perfect recovery of tape contents when the camera or driver conceals errors. Native DV contains audio and DIF metadata; HDV contains its original MPEG transport stream. A checksum proves integrity of the captured bytes, not of the original tape.

### Mandatory constraints

- Pure Go application code; CGO_ENABLED=0; no external executable, C/C++ shim, third-party native DLL or custom kernel driver.
- Windows system DLLs and installed IEEE 1394/AV/C drivers are explicitly permitted and required.
- Windows AMD64 first; do not claim x86 or ARM64 support until validated.
- Bounded streaming memory, context cancellation, explicit ownership and deterministic shutdown.
- Idiomatic Go, concrete types, interfaces only at external boundaries, no DI framework, reflection, global singleton or unnecessary abstractions.
- No CLI, GUI, AVI muxer, decoder, scene splitting, automatic repair, installer or driver management in the core package.
- Compile-only validation by default; hardware acceptance checks below are manual unless automated tests are explicitly requested.

## 2. Dependencies and reference implementations

| Dependency | Use | Decision |
|---|---|---|
| golang.org/x/sys/windows | GUIDs, DLL calls, Windows handles, callbacks and memory APIs | Required |
| Go syscall.SyscallN | Typed wrappers for COM vtable calls | Required, Windows only |
| unsafe, runtime, sync, sync/atomic | ABI, thread affinity, lifetime and concurrency | Internal only |
| io, context, crypto/sha256, time, errors | Public boundaries, streaming, integrity | Standard library |
| github.com/asticode/go-astits | Optional read-only MPEG-TS interpretation | Evaluate after native capture works; do not use for writing/remuxing |
| go-ole/go-ole | COM helper library | Not required; custom typed COM interfaces still needed |
| ebitengine/purego | Native FFI | Not required on Windows |

Reference projects (not runtime dependencies):

- https://github.com/applied-talent-com/firewire-capture — investigate its native DV/HDV sinks, media negotiation and transport behavior; verify license and exact revision before reuse.
- https://github.com/mak0t0san/WinDV2 — DV device and metadata behavior reference.
- https://github.com/hfiggs/WinDV — historical DV capture reference.
- https://mediaarea.net/DVRescue — DV integrity and archival diagnostics reference.

No ready-made complete pure-Go Windows DV/HDV capture library was established in the preceding research. Do not assume an upstream implementation or its license without checking the pinned source. Use Microsoft SDK headers as ABI reference, not guessed vtable layouts. No SDK is required on the end user's system. Pin dependency versions after checking compatibility; do not invent version numbers.

## 3. Architecture

```mermaid
flowchart TD
  A[FireWire camera / tape deck] --> B[Windows IEEE 1394 and AV/C stack]
  B --> C[MSDV or MSTape DirectShow source]
  C --> D[Custom Go COM sink input pin]
  D --> E[Bounded preallocated buffer pool and FIFO]
  E --> F[Single writer goroutine]
  F --> G[Caller io.Writer]
  F --> H[SHA-256 and lightweight validator]
  H --> I[CaptureResult and progress snapshots]
  J[Locked COM owner thread] --> C
  J --> D
  K[Device API] --> J
```

Use explicit direct pin connection (`IGraphBuilder.ConnectDirect`) with a verified native media type. Never use intelligent rendering that could insert a decoder or format converter. No preview graph, DV splitter or MPEG demultiplexer is required for archival capture.

### Package layout

```text
dvcapture-go/
  go.mod
  LICENSE
  README.md
  AGENTS.md
  device.go
  capture.go
  transport.go
  types.go
  errors.go
  backend_windows_amd64.go
  backend_unsupported.go
  internal/
    wincom/       # ABI, GUIDs, HRESULT, native memory, owner thread
    directshow/   # source enumeration, typed wrappers, graph, transport
    sink/         # COM identities, filter, pin, enumerators, receive
    stream/       # bounded buffer pool, writer, counters
    dv/           # read-only DIF frame assembly and metadata
    hdv/          # read-only TS framing and continuity checks
```

Module path is chosen by repository owner (e.g. github.com/archeopternix/dvcapture-go); package name `dvcapture`. Platform-independent public types compile on other platforms, returning ErrUnsupportedPlatform for capture operations. Use build constraints for native ABI code. Keep package boundaries acyclic and internal until a second independent consumer justifies exporting them.

## 4. Public API contract

```go
package dvcapture

import (
    "context"
    "io"
    "time"
)

type Format string
const (
    FormatAuto Format = "auto"
    FormatDV   Format = "dv"
    FormatHDV  Format = "hdv"
)

type DeviceInfo struct {
    ID string // opaque DirectShow moniker display name
    Name string
    Formats []Format // nil if not yet known
}

type Capabilities struct {
    Play, Stop, Pause, Rewind, FastForward, Timecode bool
}

type Timecode struct {
    Hours, Minutes, Seconds, Frames int
    DropFrame bool
    RateNumerator, RateDenominator int
}

type TransportCommand uint8
const (
    Play TransportCommand = iota + 1
    Stop
    Pause
    Rewind
    FastForward
)

type CaptureOptions struct {
    Format Format // empty = auto
    AutoPlay bool
    AutoStop bool
    BufferBytes int // zero = 32 MiB
    IdleTimeout time.Duration // zero = default; negative = disabled
    Validation bool
}

type Progress struct {
    BytesReceived, BytesWritten int64
    SamplesReceived int64
    FramesObserved *int64 // nil when unavailable
    QueueBytes int64
    Elapsed time.Duration
    LastTimecode *Timecode
}

type Diagnostics struct {
    DriverDroppedFrames *int64
    SampleDiscontinuities int64
    InvalidDIFBlocks int64
    TSContinuityErrors int64
    TSTransportErrors int64
    TrailingBytes int64
    ValidationComplete bool
}

type CaptureResult struct {
    Format Format
    BytesReceived, BytesWritten int64
    StartedAt, FinishedAt time.Time
    FirstTimecode, LastTimecode *Timecode
    SHA256 string // exactly the bytes accepted by the writer
    Diagnostics Diagnostics
    Complete bool // normal requested completion, not proof of tape integrity
    Reason EndReason
}

type EndReason string
const (
    EndStopped EndReason = "stopped"
    EndOfStream EndReason = "end_of_stream"
    EndIdle EndReason = "idle_timeout"
    EndCanceled EndReason = "canceled"
    EndFailure EndReason = "failure"
)

func Devices(ctx context.Context) ([]DeviceInfo, error)
func Open(ctx context.Context, id string) (*Device, error)
func (d *Device) Capabilities(ctx context.Context) (Capabilities, error)
func (d *Device) Transport(ctx context.Context, cmd TransportCommand) error
func (d *Device) Timecode(ctx context.Context) (Timecode, error)
func (d *Device) Capture(ctx context.Context, w io.Writer, opts CaptureOptions) (*Session, error)
func (d *Device) Close() error
func (s *Session) Progress() Progress
func (s *Session) Stop(ctx context.Context) error
func (s *Session) Wait() (CaptureResult, error)
```

This is an API specification, not a compilable standalone source file. Capture initializes the graph and starts the session, then returns without waiting for the tape to finish. Wait blocks and is repeatable; Stop requests graceful termination and waits for completion, with context limiting the caller's wait. A timed-out Stop does not mean native teardown has finished. Close is idempotent, stops any active session and releases native resources. Exactly one capture per device instance; reject concurrent captures. Serialize transport operations on the owner thread; reject disruptive rewind/fast-forward/pause during active capture unless explicitly supported later. Progress returns an immutable snapshot; no user callback is invoked on a COM streaming thread.

The caller owns the io.Writer and its Close/Sync operations. A generic io.Writer can block indefinitely; cancellation cannot forcibly interrupt it. The caller must provide a writer that returns promptly or supports external cancellation. Never launch an unbounded number of write goroutines to disguise a stuck writer. Context cancellation stops intake and attempts to drain accepted bytes; return partial results on failure. Document that a driver COM call may also be uninterruptible; do not promise hard real-time cancellation.

## 5. Windows prerequisite and device discovery

Require an installed functioning OHCI IEEE 1394 controller, appropriate Windows drivers and a camera in VCR/playback mode. Disable HDV-to-DV i.LINK conversion when capturing HDV. Prefer native format detection; mixed-format tapes are not supported in one session. Do not assume that a tape-end event is reliably reported.

1. Start an owner goroutine with runtime.LockOSThread; initialize COM with CoInitializeEx using the MTA model initially. Handle S_OK/S_FALSE and balance CoUninitialize; RPC_E_CHANGED_MODE is an explicit initialization failure on this dedicated thread.
2. Create the system device enumerator (`CLSID_SystemDeviceEnum`, `ICreateDevEnum`). Enumerate `CLSID_VideoInputDeviceCategory`; distinguish S_FALSE (empty category) from failure.
3. Obtain moniker display name and property bag FriendlyName; DevicePath is optional. Use opaque moniker ID rather than friendly name as identity. Release monikers, property bags and allocated strings correctly.
4. Bind candidate monikers to IBaseFilter. Inspect output pins, direction and native advertised media types. Identify DV interleaved media and MPEG-2 transport stream; do not classify by camera name alone. Some devices expose valid types only during playback. Report unknown until verified.
5. Probe IAMExtDevice, IAMExtTransport and IAMTimecodeReader via QueryInterface on the source and relevant pins as appropriate. Unsupported interfaces are capability omissions, not fatal discovery errors.
6. Release resources on every error path in reverse ownership order. Do not retain COM pointers outside their owner context unless explicitly marshaled or valid for the threading model.

## 6. COM ABI layer

Implement only the required interfaces. Use SDK definitions from `unknwn.h`, `objidl.h`, `strmif.h`, `control.h`, `edevdefs.h`, `uuids.h`, `ksmedia.h` as applicable. Verify GUIDs, inherited method order, struct sizes/offsets, pointer widths and signed HRESULT interpretation against the actual SDK. On AMD64, use Windows ABI, not Linux ABI. A HRESULT is signed 32-bit even on a 64-bit host; S_FALSE is not failure.

### Outbound interfaces

| Interface | Required operations |
|---|---|
| IUnknown | QueryInterface, AddRef, Release |
| ICreateDevEnum / IEnumMoniker / IMoniker | Enumerate and bind devices |
| IPropertyBag / IBindCtx | Read identity properties and binding |
| IGraphBuilder / IFilterGraph | AddFilter, ConnectDirect, Disconnect, RemoveFilter |
| IBaseFilter / IEnumPins / IPin | Find output pins, inspect direction and peer |
| IEnumMediaTypes | Enumerate and free media types |
| IMediaControl | Run, Stop, GetState (account for asynchronous transitions) |
| IMediaEvent / IMediaEventEx | Event retrieval and FreeEventParams |
| IMediaSample | GetPointer, GetActualDataLength, GetSize, IsDiscontinuity, optional timestamps |
| IAMExtTransport / IAMExtDevice / IAMTimecodeReader | Optional tape control and timecode |
| IAMDroppedFrames | Optional driver-reported loss |
| IMemAllocator | Optional allocator negotiation using system allocator |

Use typed wrappers over syscall.SyscallN. Map HRESULT errors to a structured Go error containing operation, code and context. Use CoTaskMemFree for COM task allocations, VariantClear for VARIANTs, and Release for interface references. AM_MEDIA_TYPE includes a format buffer and optional pUnk; deep-copy and free according to ownership. Do not free borrowed media types. Handle S_OK versus S_FALSE for enumerators and sample predicates explicitly.

### Go-backed COM objects: critical implementation decision

- Allocate native COM headers, vtables and any native-retained state using a Windows native allocator (e.g. process heap or CoTaskMemAlloc). Native memory must not contain Go pointers. Store a numeric instance handle/token, not a Go object pointer.
- Maintain a minimal synchronized callback-dispatch registry mapping tokens to Go state for the duration of live COM objects. This is an ABI bridge, not a global application singleton; no device/session state is accessed except through registered instance handles. Alternative pinned-memory designs require proof of Go pointer-rule compliance.
- Create a fixed set of callback trampolines via windows.NewCallback or syscall.NewCallback, reused across instances. Do not generate callbacks for every sample or every instance; callback slots are finite.
- All callback signatures must obey supported callback ABI and argument widths. Methods involving by-value structures or non-integer ABI classes need explicit verification; do not emulate them with incorrect uintptr argument counts.
- COM identity: QueryInterface(IID_IUnknown) returns one canonical identity per object, AddRef on success; unknown IID => E_NOINTERFACE and nil output. Use atomic reference counting. A pin/enumerator may be a separate COM identity with explicit parent references and no unbreakable reference cycles.
- Protect destruction against concurrent callback entry and in-flight receive. Unregister state and free native memory only after reference ownership and callbacks are quiescent. Never hold a Go mutex across a call into an external COM object that may re-enter the sink.
- Recover panics at callback boundary; return an appropriate HRESULT for methods that return HRESULT and record fatal session state. For AddRef/Release preserve COM reference semantics rather than returning HRESULT. Never let a panic cross native ABI.
- Keep outbound temporary Go buffers alive with runtime.KeepAlive where necessary; native components must not retain them. No Go pointer passed for indefinite storage.
- Native pointer inputs are trusted only to the extent required by COM; check nil output parameters, size ranges and integer overflow before creating unsafe.Slice.

## 7. Custom DirectShow sink — variant C

Build a renderer-like filter with exactly one input pin and no output pins. Implement COM interfaces in full vtable order even when an optional method returns E_NOTIMPL. Do not return success for unsupported behavior. Reuse the Windows memory allocator implementation when compatible rather than writing a custom allocator.

### Filter object

- IUnknown, IPersist, IMediaFilter, IBaseFilter (inherited vtable layout).
- GetClassID: stable project GUID; no registry registration required because filter is instantiated directly in process.
- Stop, Pause, Run, GetState: maintain synchronized filter state, wake blocked receive paths on stop, accept valid state transitions. Handle preroll without a display clock; prove graph startup does not wait forever for an inappropriate renderer transition.
- SetSyncSource/GetSyncSource: manage IReferenceClock ownership if supplied; no scheduling or dropping by wall clock.
- EnumPins/FindPin: enumerate one stable input pin; return AddRef'd interfaces.
- QueryFilterInfo/JoinFilterGraph: correctly manage graph reference semantics and avoid graph-reference cycles. QueryVendorInfo may return E_NOTIMPL.

### Input pin object

- IUnknown, IPin and IMemInputPin, with distinct native interface headers and common object identity.
- ReceiveConnection: reject wrong direction, duplicate connection or non-native media; deep-copy negotiated type and own peer reference.
- Connect on an input pin: reject appropriately. Disconnect: only when valid graph state; release peer and media type.
- ConnectedTo/ConnectionMediaType: return correct reference/deep copy. QueryDirection => input. QueryId/QueryPinInfo return owned outputs per COM contract.
- QueryAccept: accept only supported native types. EnumMediaTypes provides preferred types or a valid empty enumerator. QueryInternalConnections may return E_NOTIMPL.
- BeginFlush/EndFlush: stop accepting samples during flush; wake any waiters; never mix previous segment data into a new segment silently. NewSegment records boundary information; EndOfStream signals owner thread and drains queue.
- GetAllocator/NotifyAllocator/GetAllocatorRequirements: negotiate upstream allocator, validate sample capacity and retain/release allocator as necessary. Use `CLSID_MemoryAllocator` if a default allocator is required. Do not assume allocator must always be created by the sink.
- ReceiveCanBlock: report accurately; callbacks perform short bounded synchronization and copying, but do not wait for filesystem I/O or queue space.
- ReceiveMultiple: process in order; set processed count accurately on partial failure. Propagate S_FALSE or failure appropriately.

### Enumerator objects

IEnumPins and IEnumMediaTypes: Next, Skip, Reset, Clone. Respect cFetched rules, S_FALSE for short enumeration, reference ownership, deep-copy format data. Each clone has independent cursor and owns required parent state.

### Receive algorithm

```text
Receive(sample):
  if flushing/stopped: return appropriate rejection HRESULT
  if fatal session state: return failure HRESULT
  read GetActualDataLength and GetSize; reject invalid lengths
  obtain sample pointer; read discontinuity and dynamic media type if present
  reject or terminate on incompatible media change; record boundary
  reserve enough bounded pool capacity for entire sample
  if reservation fails: record overflow, signal fatal, return failure
  copy exact sample bytes into owned blocks in delivery order
  enqueue all blocks atomically with associated sequence/sample flags
  update received counters; signal writer
  return S_OK
```

Do not retain IMediaSample.GetPointer after Receive returns. Never write a partial sample due solely to queue exhaustion: reserve all blocks first. A sample larger than configured capacity fails explicitly. If concurrent Receive calls occur, serialize acceptance/order at the pin boundary and document that the source must deliver meaningful order. No file writes, parsing, user callbacks, COM graph Stop or blocking channel sends in Receive. Record failure through an internal signal; owner thread handles graph teardown outside the callback.

Dynamic media types returned from IMediaSample.GetMediaType have their own ownership rules. A mid-session DV/HDV format switch ends the current session with a clear diagnostic; V1 never concatenates incompatible formats or silently drops the first changed sample while reporting success.

## 8. Graph creation and lifecycle

State machine: Open -> Starting -> Capturing -> Stopping -> Finished; failure from any active state goes to cleanup and Finished with error. Closed is terminal for the device. Only the owner thread changes graph state.

1. Resolve selected device and source pin. Probe requested format; for Auto, use negotiated native type, not file extension. If several types are plausible, choose actual active native output or return ambiguity.
2. Instantiate FilterGraph, add source and directly instantiated Go sink; ConnectDirect using verified AM_MEDIA_TYPE. Read back ConnectionMediaType and reject conversion/non-native output.
3. Start writer before graph Run. Run graph and inspect HRESULT/state. Support manual playback or optional AutoPlay via IAMExtTransport. Device-specific order of graph Run and Play is a hardware-validation item.
4. Owner loop handles commands, context cancellation, progress timer, idle timeout, fatal sink signal and graph events. Use nonblocking event polling or suitable Windows event waiting. Do not block the owner indefinitely in GetEvent. Free event parameters exactly once.
5. Handle EC_COMPLETE (where supported), EC_ERRORABORT, EC_DEVICE_LOST and other relevant events. Idle timeout is a heuristic, not proof of end-of-tape. Distinguish startup with no data from end after data. If signal resumes after blank tape gaps, user may need longer or disabled timeout.
6. On requested stop/failure, stop accepting new samples at a well-defined boundary, stop graph on owner thread, wait for callbacks to quiesce, close queue once, drain accepted data where writer remains healthy, finalize result. If AutoStop enabled, issue best-effort tape Stop; report failure separately or join errors.
7. Disconnect/remove filters, release enumerators/pins/source/sink/graph/clock/allocator in valid order; wait for native references before freeing sink resources. CoUninitialize on same owner thread after device Close.

Capture error and cleanup error must both be retained (errors.Join when appropriate). Stop must not run on a streaming callback thread. No forced native memory freeing to meet a timeout.

## 9. Streaming and memory

Default pool 32 MiB, e.g. 256 KiB blocks, configured via BufferBytes; validate minimum, maximum and alignment. At 3.6 MB/s this covers about nine seconds of normal DV data (approximate). One FIFO and one writer goroutine. Use a fixed block pool and bounded descriptors, not an unbounded channel or per-sample allocations. Metadata diagnostics are bounded counters plus first/last observations; optionally a fixed-size recent-issue ring. Do not retain the video in memory.

Write blocks in order; handle short writes, invalid counts and errors. Update SHA-256 only for bytes actually accepted by writer; do not claim persistence on disk (caller handles Sync). On writer error, stop intake, discard unwritable queued data with counters, return partial result and primary error. On overflow, fail capture rather than silently dropping bytes; continue draining earlier accepted samples if possible. A validator must never change output bytes; if it cannot keep pace, fail or explicitly mark validation incomplete according to documented policy. Keep capture counters and parsing counters distinct.

## 10. Native formats and integrity checks

### DV

For baseline SD DV25, recognize native interleaved DV media types (e.g. MEDIATYPE_Interleaved with MEDIASUBTYPE_dvsd; confirm actual SDK and pin capabilities). Support PAL 625/50 (144000 bytes/frame) and NTSC 525/60 (120000 bytes/frame). Do not assume a DirectShow sample equals one complete frame. Frame assembler works across sample boundaries with bounded carry. DIF blocks are 80 bytes; validate sequence/section/block identifiers against DV specification. Extract subcode timecode and VAUX/AAUX recording date/time packs when valid, preserving unknown values and distinguishing recording date from tape timecode. Detect frame discontinuities without treating every timecode reset as physical data loss. Unsupported DVCPRO/DV50/DV100 types must be rejected unless explicitly implemented.

### HDV

Accept native MPEG-2 transport media types from MSTape only after validation. Detect 188-byte TS packet framing and verify whether the driver exposes extra prefixes or other framing (e.g. 192-byte packets). Preserve delivered bytes exactly; if nonstandard framing is observed, report it rather than stripping bytes silently. A separate derived-file operation may normalize framing later, outside this package.

Validate sync byte alignment, PID continuity counters (payload-bearing packets, duplicates and adaptation-only packets handled correctly), transport error indicator, adaptation field bounds, discontinuity indicator, PAT/PMT, PCR and PTS/DTS where available. Account for timestamp wrap and resets. Do not count MPEG packets or GOPs as video frames. HDV recording timestamps/timecode may need camera-specific metadata parsing; report unknown when unavailable. go-astits is optional for semantic parsing; raw framing and continuity checks can be implemented with small standard-library code. Never use a demux/remux pipeline as the archival writer.

### Diagnostic semantics

Distinguish native samples, bytes, observed DV frames, MPEG transport packets, source-reported dropped frames and parser anomalies. Driver-reported counts may be cumulative: take baseline and delta if supported; otherwise nil. Zero detected anomalies does not prove the tape was error-free. Validation enabled but unsupported/incomplete must be explicit. Capture may be successful with anomalies; users decide whether to re-read the tape. Keep checksums of different captures separate.

## 11. Transport control

Use IAMExtTransport and documented ED_MODE_* constants for play, stop, pause, rewind and fast forward. Do not invent numeric constants or assume all commands work. Query capability and current state where supported. Transport calls must be serialized with graph operations. Rewind completion detection is device-dependent; package exposes the command, not a guarantee of automatic rewind-to-start. IAMTimecodeReader is optional; parse documented TIMECODE structures including drop-frame semantics; do not confuse graph sample timestamps with tape timecode. Avoid excessive device polling during capture.

## 12. Error model

Define errors usable with errors.Is: ErrUnsupportedPlatform, ErrDeviceNotFound, ErrUnsupportedFormat, ErrUnsupportedOperation, ErrBusy, ErrClosed, ErrBufferOverflow, ErrDeviceLost, ErrIdleTimeout, ErrMediaTypeChanged, ErrNoData, ErrInvalidSample. Provide a typed HRESULT error with operation and code. Wrap I/O errors preserving original cause. Invalid argument errors occur before starting native capture. Session.Wait always returns a result even if partial; repeated calls return identical immutable result. No silent retry or automatic modification of archival bytes.

## 13. Example consumer (separate CLI repository)

```go
// Error handling shown for the capture lifecycle; output extension is
// selected by the caller after format discovery or result inspection.
devices, err := dvcapture.Devices(ctx)
if err != nil { return err }
if len(devices) == 0 { return errors.New("no tape device") }
dev, err := dvcapture.Open(ctx, devices[0].ID)
if err != nil { return err }
defer dev.Close()
f, err := os.OpenFile("Band001.partial", os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0644)
if err != nil { return err }
session, err := dev.Capture(ctx, f, dvcapture.CaptureOptions{
    Format: dvcapture.FormatAuto, AutoPlay: true, AutoStop: true,
    Validation: true,
})
if err != nil { return errors.Join(err, f.Close()) }
result, captureErr := session.Wait()
fileErr := errors.Join(f.Sync(), f.Close())
// Caller writes a JSON report, preserves partial output on error,
// and renames only after successful capture and durable file finalization.
_ = result
return errors.Join(captureErr, fileErr)
```

The package never names files, creates folders, decides overwrite policy or performs CLI logging. A CLI can use signal.NotifyContext and periodically query Progress. JSON sidecars and file hashes are consumer responsibilities (result supplies computed hash).

## 14. Implementation sequence and gates

| Phase | Deliverable | Estimated effort (person-days) |
|---|---|---:|
| 0 | Verify Windows hardware, native source pin/media type and reference app | 1–2 |
| 1 | Minimal native COM wrappers, owner thread, enumeration | 3–4 |
| 2 | Custom COM sink identity, pin, allocator, graph, callback lifetime | 5–8 |
| 3 | Actual DV capture, byte preservation, cancellation | 2–4 |
| 4 | Actual HDV capture and framing verification | 2–4 |
| 5 | Transport, bounded streaming, error paths, progress and checksum | 3–5 |
| 6 | DV/HDV diagnostics and manual hardware acceptance | 4–7 |
| Total | Indicative, excluding hardware procurement | 20–34 |

First gate: capture at least 60 seconds of native DV and HDV through the custom Go sink on Windows AMD64. Compare with a known-good reference capture of the same tape interval; compare aligned frame/packet payloads, not arbitrary full-file hashes across differently aligned reads. Confirm no decoder in graph, no CGO or C shim and valid callback lifetime. If driver only exposes x86 or sink ABI proves incompatible, stop and document the limitation; do not silently replace variant C with Sample Grabber or a helper executable.

## 15. Acceptance checklist (manual, actual hardware)

| Case | Expected outcome |
|---|---|
| No FireWire device | Empty list or specific documented error; no crash |
| DV PAL and NTSC | Native bytes, correct frame geometry, playable archival file |
| HDV 1080i and optionally 720p | Native transport data, audio preserved, correct detected framing |
| Camera set to downconvert | Detect DV; explicit HDV request rejected, no misleading extension |
| One-hour tape capture | Stable bounded RAM, no application-induced drops, correct byte count/hash |
| Ctrl+C or Stop | Orderly shutdown; accepted prefix retained; repeatable Wait result |
| Unplug camera | Device-lost error, partial output retained, no use-after-free |
| Blank region / end of tape | Correct idle/event reason, no false claim of complete tape |
| Slow writer / full disk | Explicit overflow or writer error; no silent byte loss |
| Short writes | Exact accepted-byte accounting and hash; error where required |
| Mixed DV/HDV tape | Explicit format boundary; no mixed output presented as valid native stream |
| Repeated open/capture/close | No accumulating callbacks, leaked references, handles or goroutines |
| Unsupported transport/timecode | Capability false or typed unsupported error |
| Damaged tape | Original delivered bytes preserved and detected anomalies reported |

Check independent playback and DVRescue/TS analysis as external manual acceptance utilities only, never runtime dependencies. Verify that callback shutdown remains correct under disconnect and concurrent stop. Confirm native object lifetime with Windows diagnostics and repeated capture cycles. Hardware compatibility must be documented by model, Windows build, controller and negotiated media type.

## 16. Codex implementation rules

- Implement phases sequentially; do not start metadata parsing before proving native capture for both types.
- Keep wrappers small and typed; no generic dynamic COM invocation abstraction beyond a minimal syscall helper.
- Use exact SDK ABI; record source header and interface inheritance for each vtable. Do not guess GUIDs.
- All native unsafe code stays within internal Windows packages. Public package exposes Go values only.
- Use gofmt and compile checks after each phase. No new automated tests unless requested; manual acceptance is mandatory before release claims.
- Build in PowerShell on target: `$env:CGO_ENABLED='0'; $env:GOOS='windows'; $env:GOARCH='amd64'; go build ./...`.
- Verify dependency graph and ensure no CGoFiles in target build (e.g. inspect `go list -deps -json ./...`). On non-Windows use equivalent environment variables and cross-compile; cross-compilation does not prove runtime behavior.
- Provide concise README covering installation prerequisites, API, ownership, limitations and actual tested hardware. MIT LICENSE, .gitignore excluding binaries and capture files. Do not add a main package to this repository.

## 17. Primary technical references

- Microsoft DirectShow: https://learn.microsoft.com/en-us/windows/win32/directshow/directshow
- MSDV driver: https://learn.microsoft.com/en-us/windows/win32/directshow/msdv-driver
- MSTape driver: https://learn.microsoft.com/en-us/windows/win32/directshow/mstape-driver
- IMemInputPin: https://learn.microsoft.com/en-us/windows/win32/api/strmif/nn-strmif-imeminputpin
- IMediaSample: https://learn.microsoft.com/en-us/windows/win32/api/strmif/nn-strmif-imediasample
- IBaseFilter: https://learn.microsoft.com/en-us/windows/win32/api/strmif/nn-strmif-ibasefilter
- IPin: https://learn.microsoft.com/en-us/windows/win32/api/strmif/nn-strmif-ipin
- Go Windows bindings: https://pkg.go.dev/golang.org/x/sys/windows
- Go syscall: https://pkg.go.dev/syscall
- MPEG TS parsing: https://github.com/asticode/go-astits

## 18. Open decisions and limitations

This specification selects AMD64, MIT, a 32 MiB default buffer, asynchronous Session API and a small native-memory callback registry; these are proposed engineering defaults, not explicit user requirements. Verify Go 1.27 availability and ABI on the actual build toolchain. Reference URLs and licenses should be rechecked when pinning dependencies. The design has not been compiled, implemented or tested on Windows hardware in this task. Critical unknowns are MSTape availability on the target Windows build, actual native HDV media subtype/framing, allocator negotiation and custom COM callback lifetime. Treat phase 0–2 as feasibility gates, not as guaranteed compatibility. No fallback that violates pure Go or variant C is authorized.
