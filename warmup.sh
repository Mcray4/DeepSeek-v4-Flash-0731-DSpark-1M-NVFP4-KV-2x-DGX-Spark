#!/usr/bin/env bash
# Absorb one-time decode and chunked-prefill kernel compilation after startup.
set -uo pipefail

API="${API:-http://127.0.0.1:8888/v1/chat/completions}"
MODEL="${MODEL:-deepseek-v4-flash-dspark}"
rc=0

run_body() {
  local label="$1"
  local body="$2"
  local out code elapsed
  out="$(curl -sS -m 420 -o /dev/null -w '%{http_code} %{time_total}' \
        -H 'Content-Type: application/json' -d "$body" "$API" 2>&1)"
  code="${out%% *}"
  elapsed="${out#* }"
  if [[ "$code" == "200" ]]; then
    echo "[warmup] $label ok in ${elapsed}s"
  else
    echo "[warmup] $label FAILED (http=$code, ${elapsed}s)" >&2
    rc=1
  fi
}

for tokens in 32 256 800; do
  body='{"model":"'"$MODEL"'","messages":[{"role":"user","content":"Warmup request. Briefly describe a smart home."}],"max_tokens":'"$tokens"',"temperature":0,"stream":false,"chat_template_kwargs":{"thinking":false}}'
  run_body "decode max_tokens=$tokens" "$body"
done

# Cross MAX_NUM_BATCHED_TOKENS=16384 so chunked-prefill and sparse-routing
# metadata kernels compile before a real long Hermes prompt arrives. Stream the
# payload to curl: passing ~18k tokens as one argv entry exceeds Linux ARG_MAX.
out="$(MODEL="$MODEL" python3 - <<'PY' | curl -sS -m 420 -o /dev/null -w '%{http_code} %{time_total}' \
  -H 'Content-Type: application/json' --data-binary @- "$API" 2>&1
import json
import os
payload = {
    "model": os.environ["MODEL"],
    "messages": [{
        "role": "user",
        "content": "Chunked prefill warmup context: " + ("warmup-token " * 18000),
    }],
    "max_tokens": 16,
    "temperature": 0,
    "stream": False,
    "chat_template_kwargs": {"thinking": False},
}
print(json.dumps(payload, separators=(",", ":")))
PY
)"
code="${out%% *}"
elapsed="${out#* }"
if [[ "$code" == "200" ]]; then
  echo "[warmup] chunked-prefill ~18k tokens ok in ${elapsed}s"
else
  echo "[warmup] chunked-prefill ~18k tokens FAILED (http=$code, ${elapsed}s)" >&2
  rc=1
fi

exit "$rc"
