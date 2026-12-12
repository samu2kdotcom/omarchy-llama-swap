# omarchy-llama-swap

A native [Omarchy](https://omarchy.org) shell (Quickshell / QML) bar widget and popup control panel for [`llama-swap`](https://github.com/mostlygeek/llama-swap) local AI inference servers.

At a glance on your top bar, know whether your local GPU server is ready for API calls, which model is currently loaded in VRAM, and load or unload individual models in one click.

![omarchy-llama-swap showcase](assets/social-preview.png)

| Ready (idle, 0 models loaded) | Active (model loaded in VRAM) |
| :---: | :---: |
| ![Bar ready state](assets/bar-ready.png) | ![Bar active state](assets/bar-active.png) |

## Features

- **Traffic-light bar indicator:**
  - **Green (`OK`)** — `llama-swap` is reachable and idle (0 models occupying VRAM).
  - **Amber (`<model-id>`)** — a model is currently loaded or starting in VRAM.
  - **Red (`OFF`)** — `llama-swap` is offline / unreachable.
- **Interactive `PopupCard`:**
  - Live endpoint status and animated GPU VRAM usage bar.
  - Automatic model grouping (**LLMs**, **Voice / TTS**, **Transcription / STT**, **Images**, **Embeddings**).
  - **1-click Load / Unload per model** (`GET /upstream/<model>/health` and `POST /api/models/unload/<model>`).
  - **Unload all**, **Open Web UI**, **Manual refresh**, and a toggleable **Auto 10s / Manual** background poll switch.
- **100% self-contained & GPU-agnostic:**
  - Zero external Python dependencies (stdlib only).
  - Reads VRAM across **AMD** (Linux DRM sysfs, without waking an idle GPU), **NVIDIA** (`nvidia-smi`), and `llama-swap`'s `/api/performance` fallback.
  - Auto-detects `llama-swap` on `127.0.0.1:8080`, `:9000`, or `:8090` (or custom URL via `config.json`).
- **Safe & localized:**
  - Follows Omarchy's theme, motion (`Style.duration`), UI safety (`PlainText`, strict input validation, bounded responses), and live translations (`en`, `es`).

## Installation

```bash
git clone https://github.com/samu2kdotcom/omarchy-llama-swap.git
cd omarchy-llama-swap
./install.sh
```

`install.sh` symlinks the plugin into `~/.config/omarchy/plugins/samu2kdotcom.llama-swap`, validates it with `omarchy plugin validate`, and adds it to the right section of your bar (`omarchy bar put samu2kdotcom.llama-swap --section right`).

## Configuration (optional)

By default the widget auto-detects `llama-swap` on `http://127.0.0.1:8080`, `http://127.0.0.1:9000`, or `http://127.0.0.1:8090`.

To point to a custom port, LAN host, or API key, copy `config.example.json` to `config.json` inside the plugin directory:

```bash
cp config.example.json config.json
```

```json
{
  "url": "http://127.0.0.1:9000",
  "apiKey": "",
  "pollSeconds": 10
}
```

Environment variables `LLAMA_SWAP_URL` and `LLAMA_SWAP_API_KEY` are also supported and override `config.json`.

## Controls

- **Left click** on the bar widget: open / close the popup card.
- **Right click** on the bar widget: refresh status immediately.
- **Click `Load` / `Unload`** next to any model: warm up or unload that specific model.
- **Click `Auto 10s` / `Manual`**: toggle background polling on or off.

## Development & Validation

```bash
# Run safety & parsing regression tests
python3 -m unittest discover -s tests -v

# Validate manifest and QML with Omarchy
omarchy plugin validate .
omarchy agent look plugin .
```

## License

[MIT](LICENSE)
