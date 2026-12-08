#!/usr/bin/env bash
# Prüft, ob dein Groq-Schlüssel funktioniert und listet verfügbare Modelle.
# Nutzung: cp .env.example .env  → Schlüssel eintragen → bash scripts/test-groq.sh
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f .env ] && set -a && . ./.env && set +a
: "${GROQ_API_KEY:?GROQ_API_KEY fehlt (in .env eintragen)}"
MODEL="${GROQ_MODEL:-openai/gpt-oss-120b}"

echo "== Verfügbare Modelle =="
curl -sS https://api.groq.com/openai/v1/models -H "Authorization: Bearer $GROQ_API_KEY" \
  | python3 -c "import json,sys; [print(' -', m['id']) for m in sorted(json.load(sys.stdin)['data'], key=lambda m: m['id'])]"

echo "== Testanfrage an $MODEL =="
curl -sS https://api.groq.com/openai/v1/chat/completions \
  -H "Authorization: Bearer $GROQ_API_KEY" -H "Content-Type: application/json" \
  -d "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"Erkläre Mitose in einem Satz.\"}]}" \
  | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['choices'][0]['message']['content'] if 'choices' in d else d)"
