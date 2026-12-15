# Mediaware on the 1214 ring

Both DeepSeek aliases accept inline PDF, WAV and MP4 parts on `POST /v1/chat/completions`.
The API process on rank 0 runs [Mediaware](https://github.com/ezoushen/mediaware/tree/dc6d33b620629afddfaf7baf388befba20b2d9a1)
before vLLM validates the request. [The resolver](resolve_media.py) sends attachments to one CPU Docling
worker on the head. DeepSeek receives text and images. The other three ranks stay headless.
Clients keep their existing API routes. No gateway or change to the model weights is required.

## Install before starting the ring

From this fork's root, stage the same files on **each node**. Keep the vLLM source directory
first in `PYTHONPATH` and preserve the profile's writable cache mount. The 1214 engine image
already includes `httpx` and uses host networking.

```sh
src="$HOME/projects/mediaware"
dest="$HOME/lanes/ds41f-ring/mediaware-dc6d33b"
rev=dc6d33b620629afddfaf7baf388befba20b2d9a1
git clone https://github.com/ezoushen/mediaware.git "$src"  # skip for an existing clone
mkdir -p "$dest"
git -C "$src" archive "$rev" llm_media_bridge | tar -xf - -C "$dest"
install -m 644 gx10/mediaware/resolve_media.py "$dest/"
```

On **node 1 only**, build the CPU image from the same revision. Check that cores 10–13
are outside the model's CPU set and that the host has room for the 4 GiB limit.
The named volume caches Whisper Tiny. Allow access to the weights on first use or
preload a verified `whisper/tiny.pt` into that volume before the first speech request.

```sh
git -C "$src" archive "$rev" | docker build --target docling -t gx10-mediaware-docling:dc6d33b -
install -m 644 gx10/mediaware/compose.yaml "$dest/"
docker compose -f "$dest/compose.yaml" up -d --wait
curl -fsS http://127.0.0.1:15001/ready
```

Install the [ring profile and launcher](../README.md#configure-a-site). An existing deployment
needs a coordinated restart. The profile adds one vLLM flag,
`--middleware llm_media_bridge.asgi.MediaMiddleware`. Keep Docling running across lane switches.
If it is down, conversions fail and ordinary text and image requests still bypass conversion.

## Use and verify

See the [request examples](https://github.com/ezoushen/mediaware/blob/dc6d33b620629afddfaf7baf388befba20b2d9a1/docs/attachments.md)
or [check.py](check.py). Send a base64 PDF data URI in `file.file_data`, raw base64 WAV in
`input_audio.data` with `format=wav`, or an MP4 data URI in `video_url.url`. A filename,
client artifact reference or remote URL alone does not supply the attachment bytes.

* The middleware limits **every JSON chat request** to 16 MiB including base64 and history.
  Media preparation has a 30-second deadline. The image budget is 67 including existing images.
* Docling uses embedded PDF text and pictures with OCR disabled. Whisper Tiny transcribes
  speech. Video supplies sampled frames and speech. Use short clips. This profile does not
  implement staged uploads, long-file retrieval or the Responses API.

On macOS with FFmpeg (libx264), Samantha, Python 3, Pillow, ReportLab and httpx, generate
synthetic files in a fresh directory. Set the port to the local API or its SSH forward.

```sh
files=$(mktemp -d)
here="$PWD/gx10/mediaware"
(cd "$files" && bash "$here/fixtures.sh")
python3 "$here/check.py" "$files" --port 8000
```

The checks cover both aliases, malformed input, text, PDF text and images, speech, and three
video colors over SSE. Also run [the original smoke checks](../README.md#checks-and-rollback).
To roll back only Mediaware, restore the profile and launcher from `a82ebd8e9` while stopped,
stop the converter with `docker compose -f "$dest/compose.yaml" stop` and restart the ring.
This keeps the 1214 weights, cache and GLP-27 settings.
