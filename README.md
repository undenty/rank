# ComfyPocket

A native iOS companion for a ComfyUI server. It does the two things the web UI
is bad at on a phone — **turning knobs** and **watching a render** — and leaves
graph surgery on the desktop where it belongs.

- **Workflows** — import a workflow exported as *API Format*, then edit every
  node input with real iOS controls: sliders with the node's true ranges,
  dropdowns populated from the models actually installed on the server,
  multiline prompt editors, and a dice button for seeds.
- **Monitor** — a live WebSocket connection shows the running node, step
  progress, elapsed time, sampler preview frames, and errors as they happen.
- **Queue** — see what's running and waiting (including prompts started from
  the desktop), cancel individual items, clear the queue, interrupt a run.
- **Gallery** — browse the server's output history, zoom, share, save to
  Photos, or pull the graph behind a good result back into your workflow list.
- **Server** — VRAM and RAM usage per device, ComfyUI/Python versions, and a
  button to unload models.

## Requirements

- Xcode 16 or newer (the project uses filesystem-synchronized groups)
- iOS 17.0+ on the device
- A ComfyUI instance started with `--listen`, e.g.
  `python main.py --listen 0.0.0.0 --port 8188`

## Getting started

1. Open `ComfyPocket.xcodeproj`.
2. Select the **ComfyPocket** target → *Signing & Capabilities* → pick your
   team and change `PRODUCT_BUNDLE_IDENTIFIER` from `com.example.ComfyPocket`
   to something of your own.
3. Build and run on your iPhone or iPad.
4. On first launch, enter the host and port you'd use in a browser
   (`192.168.1.10` / `8188`) and tap **Test connection**. Accept the local
   network permission prompt when iOS asks.

### Getting a workflow onto the phone

ComfyUI has two workflow formats. The one the app needs is the **API format**:

> Workflow menu → **Export (API Format)**

Then either AirDrop/save the `.json` and use **Import API JSON**, or copy the
file's contents and use **Paste JSON**. Importing the regular (web UI) export
is detected and rejected with an explanation rather than failing silently.

If you just want to try the app, **Add sample workflow** creates the stock
text-to-image graph — you'll need to point its checkpoint at a model you have.

## How it works

| Area | File |
| --- | --- |
| REST calls (`/prompt`, `/queue`, `/history`, `/object_info`, `/view`, `/free`) | `ComfyPocket/Networking/ComfyClient.swift` |
| Live `/ws` stream, reconnection, binary preview frames | `ComfyPocket/Networking/ComfySocket.swift` |
| Event normalisation across ComfyUI versions | `ComfyPocket/Model/ComfyEvent.swift` |
| Run tracking, queue/history snapshots, commands | `ComfyPocket/Stores/RunMonitor.swift` |
| Workflow storage and import | `ComfyPocket/Stores/WorkflowStore.swift` |
| `/object_info` → typed controls | `ComfyPocket/Model/NodeSchema.swift` |
| Control rendering per input type | `ComfyPocket/Views/Workflows/InputControlView.swift` |

Workflows are stored as the exact JSON that came in, and only the leaf values
you edit are rewritten — so unknown custom-node inputs survive a round trip
untouched.

`/object_info` is what turns raw JSON into typed controls. When it can't be
fetched (server offline, or you're editing on the train), controls fall back to
the value's own type: numbers get keyboards instead of ranged sliders and
dropdowns become text fields, but editing still works.

## Known limits

- **Editing values only.** You can't add, delete, or rewire nodes — that's a
  deliberate scope choice. Connections are shown read-only on each node screen.
- **Progress is per-client.** ComfyUI sends execution events only to the client
  that submitted the prompt, so a run started on your desktop shows up in the
  queue and gallery but won't report node-level progress here.
- **No true background monitoring.** iOS suspends the WebSocket shortly after
  the app leaves the foreground. Completion notifications fire during the grace
  period; beyond that, state is refreshed when you come back.
- **ATS is relaxed.** `NSAllowsArbitraryLoads` is set in `Config/Info.plist`
  because ATS blocks plain HTTP to a private IP such as `192.168.1.10`, and
  `NSAllowsLocalNetworking` alone doesn't cover those ranges. If you put
  ComfyUI behind HTTPS, you can remove that key and enable **Use HTTPS**.
- **No authentication.** The app targets a LAN instance reached directly. A
  reverse proxy needing a token or basic auth isn't supported yet.
