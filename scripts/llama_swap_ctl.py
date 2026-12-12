#!/usr/bin/env python3
"""Self-contained helper for the omarchy-llama-swap bar widget.

Zero external dependencies (Python 3 stdlib only).
Works with AMD (sysfs), NVIDIA (nvidia-smi), and llama-swap /api/performance.

Commands:
  llama_swap_ctl.py --json               Print bounded JSON snapshot for QML
  llama_swap_ctl.py --unload [model_id]  Unload a specific model or all models
  llama_swap_ctl.py --load <model_id>    Warm up / load a specific model
  llama_swap_ctl.py --open-ui            Open the llama-swap Web UI via xdg-open
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

PLUGIN_DIR = Path(__file__).resolve().parent.parent
CONFIG_FILE = PLUGIN_DIR / "config.json"

MAX_HTTP_BYTES = 262_144
MAX_MODELS = 32
MODEL_ID_RE = re.compile(r"^[a-zA-Z0-9._:/-]{1,96}$")
DEFAULT_CANDIDATE_URLS = (
    "http://127.0.0.1:8080",
    "http://127.0.0.1:9000",
    "http://127.0.0.1:8090",
)

CATEGORY_ORDER = {"LLM": 0, "TTS": 1, "STT": 2, "IMAGE": 3, "EMBED": 4}


def sanitize_plain(value: Any, max_len: int = 120) -> str:
    """Neutralize markup-shaped text and bound length for safe UI rendering."""
    s = "" if value is None else str(value)
    s = s.replace("<", "").replace(">", "")
    s = re.sub(r"[\x00-\x1f\x7f]+", " ", s).strip()
    if len(s) > max_len:
        return s[: max_len - 1].rstrip() + "…"
    return s


def validate_model_id(model_id: str) -> str:
    if not isinstance(model_id, str) or ".." in model_id or not MODEL_ID_RE.fullmatch(model_id):
        raise ValueError(f"Invalid model ID: {model_id!r}")
    return model_id


def validate_http_url(url: str) -> str:
    parsed = urllib.parse.urlparse(url.strip())
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise ValueError(f"Invalid HTTP(S) URL: {url!r}")
    return f"{parsed.scheme}://{parsed.netloc}{parsed.path}".rstrip("/")


def load_config() -> dict[str, Any]:
    cfg: dict[str, Any] = {"url": "", "apiKey": "", "pollSeconds": 10}
    if CONFIG_FILE.is_file():
        try:
            raw = CONFIG_FILE.read_bytes()[:16_384]
            data = json.loads(raw.decode("utf-8", errors="replace"))
            if isinstance(data, dict):
                if isinstance(data.get("url"), str) and data["url"].strip():
                    cfg["url"] = validate_http_url(data["url"])
                if isinstance(data.get("apiKey"), str):
                    cfg["apiKey"] = data["apiKey"].strip()[:256]
                if isinstance(data.get("pollSeconds"), (int, float)):
                    cfg["pollSeconds"] = max(3, min(300, int(data["pollSeconds"])))
        except Exception:
            pass
    env_url = os.environ.get("LLAMA_SWAP_URL", "").strip()
    if env_url:
        try:
            cfg["url"] = validate_http_url(env_url)
        except ValueError:
            pass
    env_key = os.environ.get("LLAMA_SWAP_API_KEY", "").strip()
    if env_key:
        cfg["apiKey"] = env_key[:256]
    return cfg


def build_headers(api_key: str) -> dict[str, str]:
    headers = {"Accept": "application/json"}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    return headers


def http_request(
    base_url: str,
    path: str,
    method: str = "GET",
    api_key: str = "",
    timeout: float = 1.5,
) -> tuple[int, bytes]:
    req = urllib.request.Request(
        f"{base_url.rstrip('/')}{path}",
        headers=build_headers(api_key),
        method=method,
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.status, resp.read(MAX_HTTP_BYTES)


def resolve_base_url(cfg: dict[str, Any]) -> tuple[str, bool, dict[str, Any] | None]:
    """Return (base_url, is_reachable, models_json_or_none)."""
    candidates = [cfg["url"]] if cfg["url"] else list(DEFAULT_CANDIDATE_URLS)
    api_key = cfg["apiKey"]
    for url in candidates:
        try:
            status, body = http_request(url, "/v1/models", api_key=api_key, timeout=1.2)
            if 200 <= status < 300:
                parsed = json.loads(body.decode("utf-8", errors="replace"))
                if isinstance(parsed, dict) and isinstance(parsed.get("data"), list):
                    return url, True, parsed
        except Exception:
            continue
    return candidates[0], False, None


def read_amd_sysfs_vram() -> dict[str, Any] | None:
    """Scan Linux DRM sysfs for AMD GPUs and return the largest VRAM device."""
    drm = Path("/sys/class/drm")
    if not drm.is_dir():
        return None
    best: tuple[int, int] | None = None
    for total_p in sorted(drm.glob("card*/device/mem_info_vram_total")):
        used_p = total_p.with_name("mem_info_vram_used")
        if not used_p.is_file():
            continue
        try:
            total = int(total_p.read_text().strip())
            used = int(used_p.read_text().strip())
            if total > 0 and (best is None or total > best[0]):
                best = (total, max(0, used))
        except Exception:
            continue
    if best is None:
        return None
    total, used = best
    return format_vram(used / (1024**3), total / (1024**3), "amd-sysfs")


def read_nvidia_smi_vram() -> dict[str, Any] | None:
    """Query nvidia-smi if available (sum across GPUs or primary GPU)."""
    exe = shutil.which("nvidia-smi")
    if not exe:
        return None
    try:
        out = subprocess.check_output(
            [exe, "--query-gpu=memory.used,memory.total", "--format=csv,noheader,nounits"],
            timeout=1.5,
            text=True,
            stderr=subprocess.DEVNULL,
        )
        best: tuple[float, float] | None = None
        for line in out.strip().splitlines():
            parts = [p.strip() for p in line.split(",")]
            if len(parts) >= 2:
                used_mib = float(parts[0])
                total_mib = float(parts[1])
                if total_mib > 0 and (best is None or total_mib > best[1]):
                    best = (used_mib, total_mib)
        if best is not None:
            return format_vram(best[0] / 1024.0, best[1] / 1024.0, "nvidia-smi")
    except Exception:
        pass
    return None


def read_perf_api_vram(base_url: str, api_key: str) -> dict[str, Any] | None:
    """Fallback: read GPU VRAM from llama-swap /api/performance if available."""
    try:
        status, body = http_request(base_url, "/api/performance", api_key=api_key, timeout=1.2)
        if not (200 <= status < 300):
            return None
        data = json.loads(body.decode("utf-8", errors="replace"))
        if not isinstance(data, dict):
            return None
        # Inspect latest snapshot if present
        snaps = data.get("snapshots") or data.get("history") or []
        if isinstance(snaps, list) and snaps:
            latest = snaps[-1]
            if isinstance(latest, dict):
                used = latest.get("gpu_mem_used") or latest.get("vram_used")
                total = latest.get("gpu_mem_total") or latest.get("vram_total")
                if isinstance(used, (int, float)) and isinstance(total, (int, float)) and total > 0:
                    return format_vram(used / (1024**3), total / (1024**3), "llama-swap")
    except Exception:
        pass
    return None


def format_vram(used_gb: float, total_gb: float, source: str) -> dict[str, Any]:
    used_r = round(max(0.0, used_gb), 1)
    total_r = round(max(0.1, total_gb), 1)
    free_r = round(max(0.0, total_gb - used_gb), 1)
    pct = max(0, min(100, int(round(100.0 * used_gb / total_gb)))) if total_gb > 0 else 0
    return {
        "available": True,
        "usedGb": used_r,
        "totalGb": total_r,
        "freeGb": free_r,
        "pct": pct,
        "source": source,
    }


def detect_vram(base_url: str, api_key: str, ready: bool) -> dict[str, Any]:
    for probe in (
        read_amd_sysfs_vram,
        read_nvidia_smi_vram,
        (lambda: read_perf_api_vram(base_url, api_key)) if ready else (lambda: None),
    ):
        res = probe()
        if res is not None:
            return res
    return {
        "available": False,
        "usedGb": 0.0,
        "totalGb": 0.0,
        "freeGb": 0.0,
        "pct": 0,
        "source": "none",
    }


def infer_category(model_id: str, name: str, desc: str, aliases: list[str]) -> str:
    hay = f"{model_id} {name} {desc} {' '.join(aliases)}".lower()
    if any(k in hay for k in ("asr", "whisper", "transcrip", "stt", "parakeet")):
        return "STT"
    if any(k in hay for k in ("tts", "drama-3", "drama3", "voxcpm", "kokoro", "chatterbox", "zonos", "orpheus", "speech", "voice")):
        return "TTS"
    if any(k in hay for k in ("flux", "sdxl", "stable-diffusion", "z-image", "qwen-image", "diffusion", "image-gen")):
        return "IMAGE"
    if any(k in hay for k in ("embed", "bge-", "rerank", "e5-", "nomic-embed")):
        return "EMBED"
    return "LLM"


def collect_snapshot() -> dict[str, Any]:
    cfg = load_config()
    base_url, ready, models_json = resolve_base_url(cfg)
    api_key = cfg["apiKey"]
    vram = detect_vram(base_url, api_key, ready)

    running_map: dict[str, str] = {}
    if ready:
        try:
            status, body = http_request(base_url, "/running", api_key=api_key, timeout=1.2)
            if 200 <= status < 300:
                rdata = json.loads(body.decode("utf-8", errors="replace"))
                for item in (rdata.get("running") or [])[:MAX_MODELS]:
                    if not isinstance(item, dict):
                        continue
                    mid = sanitize_plain(item.get("model"), 96)
                    st = sanitize_plain(item.get("state") or "ready", 24)
                    if mid:
                        running_map[mid] = st
        except Exception:
            pass

    models_out: list[dict[str, Any]] = []
    seen: set[str] = set()
    raw_list = (models_json or {}).get("data") or []
    for item in raw_list[:MAX_MODELS]:
        if not isinstance(item, dict):
            continue
        mid = sanitize_plain(item.get("id"), 96)
        if not mid or mid in seen:
            continue
        seen.add(mid)
        name = sanitize_plain(item.get("name") or mid, 64)
        desc = sanitize_plain(item.get("description") or "", 90)
        aliases_raw = ((item.get("meta") or {}).get("llamaswap") or {}).get("aliases") or []
        aliases = [sanitize_plain(a, 48) for a in aliases_raw[:8] if a]
        cat = infer_category(mid, name, desc, aliases)
        mstate = running_map.get(mid, "unloaded")
        models_out.append({
            "id": mid,
            "name": name,
            "description": desc,
            "category": cat,
            "modelState": mstate,
        })

    models_out.sort(key=lambda m: (CATEGORY_ORDER.get(str(m["category"]), 9), str(m["id"]).lower()))

    loaded_model = ""
    loaded_state = ""
    if running_map:
        loaded_model, loaded_state = next(iter(running_map.items()))

    if not ready:
        health = "offline"
    elif loaded_model:
        health = "starting" if loaded_state == "starting" else "active"
    else:
        health = "ready"

    return {
        "health": health,
        "ready": ready,
        "baseUrl": base_url,
        "endpoint": f"{base_url}/v1",
        "uiUrl": f"{base_url}/ui",
        "pollSeconds": cfg["pollSeconds"],
        "vramAvailable": vram["available"],
        "vramUsedGb": vram["usedGb"],
        "vramTotalGb": vram["totalGb"],
        "vramFreeGb": vram["freeGb"],
        "vramPct": vram["pct"],
        "loadedModel": loaded_model,
        "loadedState": loaded_state,
        "modelCount": len(models_out),
        "models": models_out,
    }


def unload_models(model_id: str | None = None) -> int:
    cfg = load_config()
    base_url, ready, _ = resolve_base_url(cfg)
    if not ready:
        return 1
    api_key = cfg["apiKey"]
    if model_id:
        safe_id = validate_model_id(model_id)
        quoted = urllib.parse.quote(safe_id, safe="")
        http_request(base_url, f"/api/models/unload/{quoted}", method="POST", api_key=api_key, timeout=20.0)
        return 0
    try:
        http_request(base_url, "/api/models/unload", method="POST", api_key=api_key, timeout=20.0)
    except Exception:
        http_request(base_url, "/unload", method="GET", api_key=api_key, timeout=20.0)
    return 0


def load_model(model_id: str) -> int:
    cfg = load_config()
    base_url, ready, _ = resolve_base_url(cfg)
    if not ready:
        return 1
    safe_id = validate_model_id(model_id)
    quoted = urllib.parse.quote(safe_id, safe="")
    # Hitting /upstream/<model>/health triggers llama-swap to swap in & warm up the model
    try:
        http_request(base_url, f"/upstream/{quoted}/health", method="GET", api_key=cfg["apiKey"], timeout=180.0)
    except urllib.error.HTTPError as exc:
        # Some backends return 404 on /health after successfully starting; treat <500 as started
        if exc.code >= 500:
            raise
    return 0


def open_ui() -> int:
    cfg = load_config()
    base_url, _, _ = resolve_base_url(cfg)
    ui_url = validate_http_url(f"{base_url}/ui")
    opener = shutil.which("xdg-open")
    if not opener:
        return 1
    subprocess.Popen(
        [opener, ui_url],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if not args or args[0] == "--json":
        print(json.dumps(collect_snapshot(), ensure_ascii=False))
        return 0
    if args[0] == "--unload":
        target = args[1] if len(args) > 1 and args[1].strip() else None
        return unload_models(target)
    if args[0] == "--load":
        if len(args) < 2:
            print("Missing model ID", file=sys.stderr)
            return 2
        return load_model(args[1])
    if args[0] == "--open-ui":
        return open_ui()
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
