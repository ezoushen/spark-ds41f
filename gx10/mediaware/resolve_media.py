"""Mediaware bindings for the two aliases served by the 1214 ring."""

import os

import httpx

from llm_media_bridge import MediaBridge
from llm_media_bridge.docling import DoclingProvider

MODELS = ("deepseek-v4.1-flash", "deepseek-v4.1-flash-weightless")
client = httpx.Client(base_url="http://127.0.0.1:15001", timeout=15, trust_env=False)


def resolve(scope, model):
    if model not in MODELS:
        return None
    provider = DoclingProvider(client, asr_preset=os.getenv("ASR_PRESET", "whisper_tiny"))
    return MediaBridge(provider, max_images=67)
