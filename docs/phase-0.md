# Phase 0 — Windows FireWire feasibility

## Host preflight

From the repository root in 64-bit PowerShell, run:

```powershell
.\scripts\phase0-preflight.ps1
```

If the local default policy blocks script execution, start a child PowerShell with a process-scoped policy:

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\phase0-preflight.ps1
```

The script reports the Windows build and architecture, Go version, and connected devices in the 1394, 61883, and AVC setup classes. The latter two lists are diagnostic clues. DirectShow enumeration is the test for whether the camera exposes a capture source.

On 2026-11-29, the preflight found Windows 10 22H2 build `19045.7846`, Go `1.27.4 windows/amd64`, and a started Texas Instruments OHCI controller (PCI `104C:8024`, driver INF `1394.inf`). PnPUtil returned empty lists for 61883 and AVC. Live DV and HDV checks are pending.

## Verify the native source in x64 DirectShow

Run the checks once with a known-good DV tape and once with a known-good HDV tape. Connect the camcorder or deck over FireWire, select VCR/playback mode, and cue a section with continuous audio and video. Disable HDV-to-DV i.LINK conversion for the HDV check. Start playback briefly if the pin types are missing while stopped. Reopen the source after switching the deck's output mode.

1. In [GraphStudioNext x64](https://github.com/cplussharp/graph-studio-next#latest-build), insert the deck from the video capture sources. Record its filter name and native output pin name. For DV, select the interleaved audio/video pin. For HDV, select the MPEG transport stream pin. [MSDV](https://learn.microsoft.com/en-us/windows/win32/directshow/msdv-driver) · [MSTape](https://learn.microsoft.com/en-us/windows/win32/directshow/mstape-driver)
2. Use a direct connection from the native output pin to a Null Renderer available in the x64 tool. Confirm the graph contains just the source and renderer. Inspect the connected pin's media type and record its major type, subtype, format type, sample size, and any stride data. If direct connection fails, record the HRESULT or error and the advertised media types separately. [Null Renderer](https://learn.microsoft.com/en-us/windows/win32/directshow/null-renderer-filter)
3. For DV25, expect an interleaved DV type such as `MEDIATYPE_Interleaved` / `MEDIASUBTYPE_dvsd`. For HDV, MSTape documents `MEDIATYPE_Stream` / `MEDIASUBTYPE_MPEG2_TRANSPORT_STRIDE` for both 188- and 192-byte framing. Record the actual format block and stride when available. Keep observed file framing separate from the x64 pin's negotiated framing. [MSTape output media types](https://learn.microsoft.com/en-us/windows/win32/directshow/mstape-driver#media-types)

## Capture a reference sample

Close the inspection graph to release the deck. Use a reference tool that captures raw DV or native HDV without conversion. One candidate for both formats is [firewire-capture](https://github.com/applied-talent-com/firewire-capture#usage). Upstream validates its Win32/x86 build, so use the x64 pin check above as separate evidence. Record the tool's version or commit and architecture.

From the directory containing a verified `fwcap.exe`, use a fresh output name in an existing directory outside the repository. Run each command with the corresponding tape and deck mode selected:

```powershell
.\fwcap.exe -v "D:\Captures\phase0-dv"
.\fwcap.exe -v "D:\Captures\phase0-hdv"
```

Capture a continuous interval of about 60 seconds per format, then press Enter to stop. Record the tape interval or timecodes for a later comparison. Check that the raw `.dv` and `.m2t` files contain readable video and audio with an independent tool such as [ffprobe](https://ffmpeg.org/ffprobe.html).

```powershell
ffprobe -v error -show_format -show_streams "D:\Captures\phase0-dv.dv"
ffprobe -v error -show_format -show_streams "D:\Captures\phase0-hdv.m2t"
```

For HDV, record packet spacing if measured from periodic TS sync bytes in the file. Record the file size and SHA-256 for each sample and retain the files and logs outside the repository for aligned frame or packet comparison once the Go sink is available.

```powershell
$captures = 'D:\Captures\phase0-dv.dv', 'D:\Captures\phase0-hdv.m2t'
Get-Item -LiteralPath $captures | Select-Object Name, Length
Get-FileHash -LiteralPath $captures -Algorithm SHA256
```

## Record the result

| Evidence | DV | HDV |
|---|---|---|
| Deck model, tape type, playback and i.LINK settings | Pending | Pending |
| x64 source, output pin, and direct connection result | Pending | Pending |
| Negotiated major type, subtype, format, sample size and stride | Pending | Pending |
| Reference tool revision, architecture, tape interval, bytes and SHA-256 | Pending | Pending |
| Independent video/audio check and observed file framing | Pending | Pending |

Phase 0 passes for a format when the x64 source negotiates a native connection and the reference capture yields readable audio and video on the documented setup. The custom Go sink's byte-preservation check is a later gate. [Implementation sequence](dvcapture-go-implementation-concept-v1.0.md#14-implementation-sequence-and-gates)
