# Protocollo locale GPU Monitor v1

Base URL: `http://127.0.0.1:47831`

## Endpoints

- `GET /health` — stato dell'agente e versione del protocollo.
- `GET /api/v1/snapshot` — campione completo del sistema.
- `OPTIONS` — preflight CORS per la sola origine Tornil.

## Origini consentite

- `https://tornil.it`
- `https://www.tornil.it`
- `http://localhost:8000`
- `http://127.0.0.1:8000`

L'agente deve rifiutare ogni altra origine e deve ascoltare soltanto su loopback.

## Schema snapshot

```json
{
  "protocol": 1,
  "sampledAt": 0,
  "device": {
    "name": "Apple M3 Pro",
    "utilization": null,
    "renderer": null,
    "tiler": null,
    "memoryUsed": null,
    "memoryAllocated": null
  },
  "memory": {
    "total": 0,
    "used": 0,
    "active": 0,
    "wired": 0,
    "compressed": 0,
    "swapUsed": null,
    "pressure": "—"
  },
  "processes": [
    {
      "pid": 0,
      "name": "Process",
      "gpuPercent": null,
      "gpuTime": null,
      "memory": 0,
      "threads": 0
    }
  ]
}
```

I valori `null` significano «contatore non esposto/non leggibile»; non vanno convertiti in zero. La percentuale per processo è una velocità osservata tra due campioni, non una misura retroattiva dall'avvio del processo. La memoria GPU è memoria di sistema condivisa e non una VRAM separata.

## Requisiti di sicurezza del ponte

- Solo GET/OPTIONS; niente endpoint di controllo o terminazione processi.
- Risposta CORS con `Access-Control-Allow-Origin` uguale all'origin verificato, mai `*`.
- Nessun bind su `0.0.0.0`, nessun tunnel, nessuna richiesta in uscita.
- Risposte JSON con `Cache-Control: no-store`.
- Se un contatore manca, restituire `null` e documentarne la fonte.
