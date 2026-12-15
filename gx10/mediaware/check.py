"""Check both aliases using synthetic Mediaware fixtures and a real serving endpoint."""

import argparse
import base64
import json
from pathlib import Path

import httpx


def attachment(path):
    data = base64.b64encode(path.read_bytes()).decode()
    if path.suffix == ".wav":
        return {"type": "input_audio", "input_audio": {"format": "wav", "data": data}}
    if path.suffix == ".mp4":
        return {"type": "video_url", "video_url": {"url": "data:video/mp4;base64," + data}}
    return {"type": "file", "file": {"filename": path.name, "file_data": "data:application/pdf;base64," + data}}


def check(client, model, files):
    def send(label, question, expected, *parts, stream=False):
        content = [*parts, {"type": "text", "text": question}]
        payload = dict(model=model, messages=[dict(role="user", content=content)],
                       temperature=0, max_tokens=160, reasoning_effort="none", stream=stream)
        with client.stream("POST", "/v1/chat/completions", json=payload) as reply:
            if expected is None:
                assert reply.status_code == 400 and json.loads(reply.read())["error"]["type"] == "media_error"
                print(model, label, "400 media_error", flush=True)
                return
            if reply.status_code != 200:
                raise RuntimeError((label, reply.status_code, reply.read()[:240]))
            if stream:
                assert reply.headers["content-type"].startswith("text/event-stream")
                text = ""
                for line in reply.iter_lines():
                    if line == "data: [DONE]":
                        break
                    if line.startswith("data: "):
                        item = json.loads(line[6:])
                        assert item["model"] == model
                        for choice in item["choices"]:
                            text += choice["delta"].get("content") or ""
                else:
                    raise AssertionError("Incomplete SSE stream")
            else:
                result = json.loads(reply.read())
                assert result["model"] == model
                text = result["choices"][0]["message"]["content"]
            print(model, label, text.strip()[:140], flush=True)
            assert all(word in text.lower() for word in expected), label

    send("text", "What is 73 times 17? Just the digits.", ["1241"])
    send("bad-pdf", "Read the file.", None, {"type": "file", "file": {"file_data": "data:application/pdf;base64,eHl6"}})
    send("pdf", "Give only the city on page 1.", ["lisbon"], attachment(files / "sample.pdf"))
    send("pdf-picture", "Give the city and the picture color.", ["lisbon", "blue"], attachment(files / "picture.pdf"))
    send("wav", "What is the spoken secret word? Give just the word.", ["pineapple"], attachment(files / "sample.wav"))
    for name, color in [("sample", "blue"), ("red", "red"), ("green", "green")]:
        send(name + "-mp4-sse", "Give only the spoken secret word and the first frame's color.",
             ["pineapple", color], attachment(files / (name + ".mp4")), stream=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", type=Path)
    parser.add_argument("--port", type=int, default=8000, help="Local port serving both aliases")
    args = parser.parse_args()
    with httpx.Client(base_url=f"http://127.0.0.1:{args.port}", timeout=100, trust_env=False) as client:
        for model in ("deepseek-v4.1-flash", "deepseek-v4.1-flash-weightless"):
            check(client, model, args.files)
