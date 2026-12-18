"""Stream a short Inferway completion using INFERWAY_API_KEY from the env."""

import json
import os
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


BASE_URL = "https://api.inferway.ai/v1"
MODEL_ID = "qwen/qwen4-35b-a3b-uncensored"
MAX_ATTEMPTS = 3  # initial request plus at most two retries


def error_code(body):
    try:
        return json.loads(body).get("error", {}).get("code", "unknown")
    except (json.JSONDecodeError, AttributeError):
        return "unknown"


def request_with_retries(request):
    for attempt in range(1, MAX_ATTEMPTS + 1):
        try:
            return urlopen(request, timeout=90)
        except HTTPError as exc:
            body = exc.read().decode("utf-8", errors="replace")
            print(f"HTTP status: {exc.code}; error code: {error_code(body)}", file=sys.stderr)
            if attempt == MAX_ATTEMPTS:
                raise
        except URLError as exc:
            print(f"Request failed: {exc.reason}", file=sys.stderr)
            if attempt == MAX_ATTEMPTS:
                raise
        time.sleep(attempt)


def main():
    api_key = os.environ.get("INFERWAY_API_KEY")
    if not api_key:
        raise SystemExit("INFERWAY_API_KEY is not set in this process environment.")

    headers = {"Authorization": f"Bearer {api_key}", "Accept": "application/json"}
    models_request = Request(f"{BASE_URL}/models", headers=headers)
    with request_with_retries(models_request) as response:
        models = json.load(response).get("data", [])

    selected = next((model for model in models if model.get("id") == MODEL_ID), None)
    if selected is None:
        raise SystemExit(f"Chosen model {MODEL_ID} was not returned by /models.")
    context_length = selected.get("context_length")
    if not isinstance(context_length, int) or context_length <= 0:
        raise SystemExit(f"Inferway did not return a valid context_length for {MODEL_ID}.")

    body = json.dumps(
        {
            "model": MODEL_ID,
            "messages": [{"role": "user", "content": "Reply with a short greeting."}],
            "max_tokens": min(32, context_length),
            "stream": True,
        }
    ).encode("utf-8")
    request_headers = {**headers, "Content-Type": "application/json", "Accept": "text/event-stream"}
    chat_request = Request(
        f"{BASE_URL}/chat/completions", data=body, headers=request_headers, method="POST"
    )

    with request_with_retries(chat_request) as response:
        for raw_line in response:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line.startswith("data:"):
                continue
            payload = line[5:].strip()
            if payload == "[DONE]":
                print(flush=True)
                return
            try:
                chunk = json.loads(payload)
            except json.JSONDecodeError:
                continue
            choices = chunk.get("choices", [])
            if choices:
                token = choices[0].get("delta", {}).get("content")
                if isinstance(token, str):
                    print(token, end="", flush=True)
    print()


if __name__ == "__main__":
    main()
