# GPU Monitor — macOS + Tornil

GPU Monitor is a native macOS companion for Apple Silicon, designed as a focused Activity Monitor-style dashboard for GPU performance and unified memory.

## Native dashboard

- Live GPU utilization, Renderer and Tiler indicators with one-second refresh.
- Two-minute GPU activity history chart.
- Unified-memory overview (active, wired and compressed system memory).
- GPU-attributed memory counters when exposed by the Mac's IOAccelerator driver.
- Process table with GPU time-derived activity, resident RAM and thread count.
- Menu-bar access and optional local Tornil web bridge at `127.0.0.1:47831`.
- No process termination controls and no hardware telemetry uploaded to Tornil.

**Important hardware distinction:** Apple Silicon has unified memory, not a separate dedicated VRAM pool. GPU memory is part of the Mac's physical RAM. The dashboard therefore labels GPU-attributed memory separately from total unified memory. If macOS does not expose a GPU memory counter on a given model or OS version, the value is shown as unavailable, never estimated.

## Build

Requirements: macOS 14 or later, Xcode command-line tools, Apple Silicon recommended.

```bash
bash scripts/package-app.sh
bash scripts/package-dmg.sh
```

## First launch and Gatekeeper

The DMG contains **00 - LEGGIMI PRIMA DI APRIRE.html**, a visual step-by-step guide (including an illustrative macOS Privacy & Security screen) that users can read before launching the app.

Because this build is not notarized by Apple, macOS may block its first launch. The documented approval is:
1. Move GPU Monitor to Applications.
2. Attempt to open it once and dismiss the warning.
3. Open System Settings → Privacy & Security, scroll to Security and choose **Open Anyway** for GPU Monitor.
4. Confirm the launch.

No Terminal commands and no disabling Gatekeeper are required. The illustration is indicative; exact wording and placement vary by macOS version. A fully seamless first launch requires Developer ID signing and Apple notarization; ad-hoc signing does not provide that.

## GPU data caveat

The app reads Apple GPU performance properties exposed by the IOKit `IOAccelerator` registry, process information via libproc, and VM statistics. Apple does not provide a stable public API for every per-process GPU counter. Missing counters are shown as unavailable. CI compilation is not proof that each metric is exposed or accurate on a physical M3 Pro; runtime validation on the target Mac remains necessary.

## Architecture

- **Native app**: `Sources/TornilGPUMonitor/main.swift`.
- **Web dashboard**: `sito/` (si apre da `/app/gpu-monitor/`, lotto 9c).
- **Protocol**: `PROTOCOLLO.md`.
- **Transport**: HTTP on loopback only, port `47831`; the bridge accepts only configured Tornil/local origins.
- **Privacy**: hardware and process data stay on the Mac.

## Controlli e pubblicazione

Ogni push su `main` che tocca `sito/` esegue i controlli (`.github/workflows/verifica.yml`) e poi pubblica su Aruba, nella cartella
`_privato/app/gpu-monitor/` del sito. Per pubblicare servono i Secrets `FTP_SERVER`, `FTP_USERNAME` e `FTP_PASSWORD`: finché mancano,
il flusso controlla soltanto. Dopo il caricamento il flusso rilegge dal server la versione pubblicata.

Se una pubblicazione va male: si legge il passo in errore in Actions, si corregge e si fa un nuovo push. Per tornare
indietro si annulla il commit con `git revert`.

## Licenza

Il codice proprio di questa app non ha ancora una licenza: si può leggere, ma tutti i diritti sono riservati.
