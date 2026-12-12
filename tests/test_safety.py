#!/usr/bin/env python3
"""Safety and regression tests for omarchy-llama-swap."""

from __future__ import annotations

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("llama_swap_ctl", ROOT / "scripts" / "llama_swap_ctl.py")
CTL = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(CTL)


class TestSafetyAndParsing(unittest.TestCase):
    def test_sanitize_neutralizes_markup_and_control_chars(self) -> None:
        evil = '<img src="https://example.invalid/tracker"><b>hello</b>\n\r\tworld'
        cleaned = CTL.sanitize_plain(evil, max_len=120)
        self.assertNotIn("<", cleaned)
        self.assertNotIn(">", cleaned)
        self.assertNotIn("\n", cleaned)
        self.assertNotIn("\r", cleaned)
        self.assertIn("hello", cleaned)

    def test_sanitize_bounds_length(self) -> None:
        cleaned = CTL.sanitize_plain("a" * 500, max_len=32)
        self.assertLessEqual(len(cleaned), 32)

    def test_validate_model_id_accepts_safe_ids(self) -> None:
        for mid in ("gemma-4-31b", "drama-3", "org/model:q4_k_m", "qwen3-asr"):
            self.assertEqual(CTL.validate_model_id(mid), mid)

    def test_validate_model_id_rejects_shell_and_path_traversal(self) -> None:
        for bad in ("foo; rm -rf /", "$(whoami)", "a b", "../etc/passwd", "", "x" * 120):
            with self.assertRaises(ValueError):
                CTL.validate_model_id(bad)

    def test_validate_http_url_rejects_non_http(self) -> None:
        self.assertEqual(CTL.validate_http_url("http://127.0.0.1:9000/"), "http://127.0.0.1:9000")
        self.assertEqual(CTL.validate_http_url("https://gpu.lan:9000"), "https://gpu.lan:9000")
        for bad in ("file:///etc/passwd", "javascript:alert(1)", "ftp://1.2.3.4", "not-a-url"):
            with self.assertRaises(ValueError):
                CTL.validate_http_url(bad)

    def test_category_inference(self) -> None:
        self.assertEqual(CTL.infer_category("gemma-4-31b", "Gemma 4", "Thinking LLM", []), "LLM")
        self.assertEqual(CTL.infer_category("drama-3", "Fish Audio Drama 3", "", ["tts-1"]), "TTS")
        self.assertEqual(CTL.infer_category("voxcpm2", "VoxCPM2", "48kHz voice", []), "TTS")
        self.assertEqual(CTL.infer_category("qwen3-asr", "Qwen3 ASR", "Speech recognition", ["whisper-1"]), "STT")
        self.assertEqual(CTL.infer_category("flux-dev", "FLUX", "Image diffusion", []), "IMAGE")
        self.assertEqual(CTL.infer_category("bge-m3", "BGE M3", "Embeddings", []), "EMBED")

    def test_qml_uses_plaintext_not_raw_text(self) -> None:
        import re
        qml = (ROOT / "BarWidget.qml").read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r"(?<![A-Za-z0-9_])Text\s*\{", qml),
            "BarWidget.qml must use PlainText instead of raw Text",
        )
        plain_qml = (ROOT / "PlainText.qml").read_text(encoding="utf-8")
        self.assertIn("textFormat: Text.PlainText", plain_qml)


if __name__ == "__main__":
    unittest.main()
