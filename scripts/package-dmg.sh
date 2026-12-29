#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/GPU Monitor.app"
STAGE="$DIST/dmg-stage"
DMG="$DIST/GPU-Monitor-macOS-Apple-Silicon.dmg"

if [[ ! -d "$APP" ]]; then
  echo "App bundle not found: $APP" >&2
  exit 1
fi

# Ad-hoc signature checks bundle integrity; it is not Developer ID or notarization.
xattr -cr "$APP" || true
codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/GPU Monitor.app"
ln -s /Applications "$STAGE/Applications"

# Put a first-launch Gatekeeper guide directly beside the app in the DMG.
cat > "$STAGE/00 - LEGGIMI PRIMA DI APRIRE.html" <<'HTML'
<!doctype html>
<html lang="it"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Prima apertura · GPU Monitor</title>
<style>
:root{color-scheme:light dark;font:15px -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif}
body{max-width:760px;margin:42px auto;padding:0 28px;line-height:1.55;color:CanvasText}
h1{font-size:30px;letter-spacing:-.7px;margin-bottom:4px} .sub{color:GrayText;margin-top:0}
.step{display:flex;gap:15px;margin:23px 0;align-items:flex-start}.n{background:#1684f8;color:white;border-radius:50%;width:28px;height:28px;display:grid;place-items:center;font-weight:700;flex:none}
.panel{border:1px solid color-mix(in srgb,CanvasText 18%,transparent);border-radius:15px;padding:18px;margin:20px 0;background:color-mix(in srgb,Canvas 94%,CanvasText 6%)}
.window{border:1px solid #9996;border-radius:12px;overflow:hidden;background:#f5f5f7;color:#24242a;max-width:520px;margin:14px auto;font:13px -apple-system,sans-serif;box-shadow:0 8px 28px #0002}
.bar{height:30px;background:#e8e8eb;border-bottom:1px solid #d1d1d5;display:flex;align-items:center;padding:0 12px;gap:7px}.dot{width:9px;height:9px;border-radius:50%;background:#aaa}.winbody{display:flex;min-height:200px}.side{width:34%;background:#ececf0;padding:16px 10px;color:#666;font-size:11px}.main{padding:18px;flex:1}.main h3{font-size:15px;margin:0 0 14px}.security{border:1px solid #d3d3d8;border-radius:8px;padding:12px;margin-top:12px;font-size:11px}.open{display:inline-block;background:#147efb;color:white;border-radius:6px;padding:5px 10px;font-weight:600;margin-top:8px}
.note{background:color-mix(in srgb,#e7a52a 13%,Canvas);border-radius:10px;padding:13px 15px}strong{font-weight:650}ol{padding-left:20px}
</style>
<body>
<h1>Prima di aprire GPU Monitor</h1><p class="sub">Una sola autorizzazione macOS al primo avvio · non serve Terminale</p>
<div class="panel"><strong>Perché compare l'avviso?</strong><p>Questa versione non è notarizzata da Apple. Gatekeeper può quindi chiedere una conferma manuale. Non significa che macOS abbia rilevato un malware: segnala che lo sviluppatore non è verificato da Apple.</p></div>
<div class="step"><span class="n">1</span><div><strong>Installa l'app</strong><br>Trascina <em>GPU Monitor.app</em> nella cartella <em>Applications</em>. Poi espelli il disco GPU Monitor.</div></div>
<div class="step"><span class="n">2</span><div><strong>Prova ad aprirla una volta</strong><br>Quando compare il messaggio «Apple non è in grado di verificare…», chiudi l'avviso con <em>Fine</em> o <em>Annulla</em>.</div></div>
<div class="step"><span class="n">3</span><div><strong>Autorizzala da Impostazioni di Sistema</strong><br>Apri <em>Impostazioni di Sistema → Privacy e Sicurezza</em>, scorri fino alla sezione <em>Sicurezza</em> e premi <strong>Apri comunque</strong> accanto al messaggio relativo a GPU Monitor.</div></div>
<div class="window" role="img" aria-label="Esempio illustrativo della sezione Sicurezza di macOS con il pulsante Apri comunque">
 <div class="bar"><i class="dot"></i><i class="dot"></i><i class="dot"></i><span style="margin-left:8px;color:#555">Impostazioni di Sistema</span></div>
 <div class="winbody"><div class="side">Wi-Fi<br><br>Bluetooth<br><br>Generali<br><br><b>Privacy e Sicurezza</b></div>
 <div class="main"><h3>Sicurezza</h3><div style="font-size:11px;color:#555">GPU Monitor è stata bloccata per proteggere il Mac perché proviene da uno sviluppatore non identificato.</div><div class="security">«GPU Monitor» è stata bloccata perché non proviene da uno sviluppatore identificato.<br><span class="open">Apri comunque</span></div><div style="font-size:10px;color:#888;margin-top:9px">Immagine esemplificativa: la posizione e il testo possono variare in base alla versione di macOS.</div></div></div>
</div>
<div class="step"><span class="n">4</span><div><strong>Conferma l'apertura</strong><br>Autorizza con password o Touch ID se richiesto, poi conferma <em>Apri</em>. Di norma non dovrai ripetere la procedura.</div></div>
<div class="note"><strong>Non trovi «Apri comunque»?</strong> Verifica di aver tentato prima l'apertura dell'app e che GPU Monitor sia nella cartella Applicazioni. Se il pulsante non appare, contatta l'assistenza: non disattivare Gatekeeper e non eseguire comandi copiati da Internet.</div>
<p style="color:GrayText;font-size:12px;margin-top:26px">Per eliminare del tutto questa conferma servono una firma Apple Developer ID e la notarizzazione Apple. Questa build non è notarizzata.</p>
</body></html>
HTML

cat > "$STAGE/LEGGIMI.txt" <<'TXT'
GPU MONITOR — INSTALLAZIONE

1. Trascina GPU Monitor.app in Applications.
2. Prima del primo avvio, apri il file "00 - LEGGIMI PRIMA DI APRIRE.html".
3. Segui la procedura illustrata per autorizzare l'app in Privacy e Sicurezza.
4. Espelli il disco.

Non serve Terminale. Non disattivare Gatekeeper.
Questa build è firmata ad hoc ma non è notarizzata da Apple.
TXT

hdiutil create -volname "GPU Monitor" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
hdiutil verify "$DMG"
echo "Created and verified: $DMG"
