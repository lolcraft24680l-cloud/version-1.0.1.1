# Architektur & API-Dokumentation

## Überblick

```
 ┌──────────── iPhone (SwiftUI, SwiftData) ─────────────┐
 │  Import → DocumentProcessor (PDFKit / Vision-OCR)    │
 │        → TextChunker + NLEmbedding (lokal)           │
 │        → ProcessingService ──► Groq: Themenanalyse   │
 │                             ──► Groq: Quizfragen     │
 │  Tutor  → Retriever (BM25 + Embeddings, lokal)       │
 │        → Groq (nur Auszüge) → ggf. WebResearch       │
 │  Quiz   → QuizSession (adaptiv) → LearningEngine     │
 │  Sync   → SyncService ──► Supabase (optional)        │
 └──────────────────────────────────────────────────────┘
```

- **Persistenz:** SwiftData (`Subject`, `StudyDocument`, `DocChunk`, `Topic`, `QuizQuestion`, `QuizResult`, `AnswerLog`, `ChatMessage`, `StudyDay`). Beziehungen laufen über UUIDs, das hält Migrationen und Sync einfach.
- **Dateien:** `Documents/Unterlagen/<uuid>.<ext>` mit Dateischutz `complete`.
- **Nebenläufigkeit:** Die Verarbeitung läuft über eine Warteschlange (`ProcessingService`, MainActor). OCR, Rendering und Embeddings laufen in Hintergrund-Tasks. Abgebrochene Analysen werden beim nächsten Start fortgesetzt.

## RAG – „eigene Unterlagen zuerst“

1. **Chunking:** Satzweise Abschnitte (ca. 900 Zeichen, 150 Zeichen Überlappung) mit Seitennummer.
2. **Index:** Pro Abschnitt ein Satz-Embedding (`NLEmbedding.sentenceEmbedding(for: .german)`), gespeichert als `Float`-Vektor.
3. **Suche:** Hybrid aus BM25 (Stichwörter, einfacher deutscher Stemmer) und Kosinus-Ähnlichkeit. Erwähnt die Frage „Seite N“, wird die ganze Seite einbezogen.
4. **Antwort:** Groq bekommt nur die nummerierten Auszüge und liefert JSON mit `answer`, `coverage` (`full|partial|none`), `usedExcerpts` und optional `visual`.
5. **Web-Ergänzung:** Ist `coverage` nicht `full`, sucht die App bei Wikipedia (de) und DuckDuckGo. Groq formuliert daraus eine separate, mit 🌐 gekennzeichnete Ergänzung mit Quellenlinks.

## Verwendete APIs

### Groq (KI)
- Basis-URL: `https://api.groq.com/openai/v1` (OpenAI-kompatibel), Auth: `Authorization: Bearer <key>`
- `POST /chat/completions` – Analyse, Tutor, Quiz, Bewertung. Nutzt `response_format: {"type":"json_object"}`; wird das nicht unterstützt (HTTP 400), wiederholt die App die Anfrage ohne.
- Bei `openai/gpt-oss-*`: `reasoning_effort: "low"`, `include_reasoning: false` (schneller, keine Denk-Ausgabe).
- `GET /models` – Modellliste für die Einstellungen.
- **Rate-Limits:** Bei HTTP 429 wartet der Client (`retry-after` bzw. „try again in …s“) und wiederholt bis zu 4×. Dokumente werden in Abschnitte à ca. 9000 Zeichen zerlegt, damit sie in die Token-Limits des kostenlosen Tarifs passen.
- Doku: <https://console.groq.com/docs>

### Wikipedia (Webrecherche, ohne Schlüssel)
- `https://de.wikipedia.org/w/api.php?action=query&list=search&srsearch=…` (Suche)
- `…?action=query&prop=extracts&exintro=1&explaintext=1&titles=…` (Einleitungstext)

### DuckDuckGo Instant Answer (ohne Schlüssel)
- `https://api.duckduckgo.com/?q=…&format=json&no_html=1`

### Supabase (optional)
- Auth: `POST /auth/v1/signup`, `POST /auth/v1/token?grant_type=password|refresh_token`
- Daten: `GET/POST /rest/v1/lumio_snapshots` (Upsert via `Prefer: resolution=merge-duplicates`)
- Dateien: `POST /storage/v1/object/documents/<uid>/<datei>`, `GET /storage/v1/object/authenticated/documents/…`

## KI-Antwortformate (JSON)

**Themenanalyse** (`StudyAI.analyzeSection`)
```json
{"subject":"Biologie","subjectEmoji":"🧬","documentSummary":"…",
 "topics":[{"title":"Mitose","summary":"…","keyTerms":["Chromatid"],
   "definitions":[{"term":"Mitose","definition":"…"}],"pages":[4,5],
   "examQuestions":["…"],"visual":{"kind":"mitosis"}}]}
```

**Quizfragen** (`StudyAI.generateQuestions`): `{"questions":[{"type":"multipleChoice|trueFalse|freeText|cloze|matching|ordering","prompt":"…","options":[…],"answer":"…","explanation":"…","page":5,"difficulty":2}]}`. Bei `matching` haben die Optionen die Form `"Begriff::Erklärung"`, bei `ordering` stehen sie in der richtigen Reihenfolge.

**Grafiken** (`VisualSpec`): `kind` ∈ `mitosis, cell, atom, molecule, reaction, forces, motion, functionPlot, mathSteps, timeline, process, cycle, climateZones, barChart, conceptMap`, dazu die passenden Felder (`steps`, `items`, `links`, `expression`, `element`, `formula`, `equation` …). Gezeichnet und animiert wird nativ in SwiftUI. Die KI liefert nur Daten, keinen Code.

## Lernsystem

- **SM-2:** Qualität 0–5 (aus Quiz-Trefferquote oder Selbsteinschätzung) → Intervall 1 → 3 → Intervall × EF. Bei Qualität unter 3 startet es von vorn.
- **Lernstand:** gleitender Mittelwert (60 % alt, 40 % neu). Ab 80 % gilt ein Thema als gelernt.
- **Adaptive Schwierigkeit:** Nach 2 richtigen Antworten in Folge steigt die Zielschwierigkeit, nach jedem Fehler sinkt sie. Die nächste Frage ist die mit der passendsten Schwierigkeit.
- **Schwächen trainieren:** Fragen mit Fehlern plus neu erzeugte Übungen zu den Themen mit dem schlechtesten Lernstand.
- **Lernplan:** Verteilt fällige und neue Themen auf die nächsten Tage (max. 3 pro Tag).

## Erweitern

- **Neuer Grafiktyp:** Fall in `VisualSpec.Kind` ergänzen, eine View in `VisualViews.swift` anlegen und den Typ im `promptCatalog` beschreiben.
- **Anderer KI-Anbieter:** `groqBaseURL` in den Einstellungen auf einen OpenAI-kompatiblen Endpunkt setzen.
