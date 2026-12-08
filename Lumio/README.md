# Lumio – KI-Lern-App für iOS

Lumio ist ein persönlicher KI-Nachhilfelehrer fürs iPhone. Du lädst Schulunterlagen hoch (PDFs, Fotos, Scans), und die App macht daraus automatisch Lernthemen, Zusammenfassungen, Quizfragen, einen Lernplan und animierte Erklärungen. Die KI läuft über die **Groq-API**.

<p align="center"><img src="docs/vorschau.png" width="100%" alt="Design-Vorschau"></p>
<p align="center"><img src="docs/vorschau-2.png" width="70%" alt="Visualisierungen"></p>

## Funktionen

| Bereich | Was passiert |
|---|---|
| **Bibliothek** | PDF, JPG/PNG, Text importieren (mehrere gleichzeitig), Fotos aus der Mediathek, Arbeitsblätter mit der Kamera scannen. Umbenennen, löschen, Fächern und Ordnern zuordnen. Verarbeitungsstatus mit Fortschritt. |
| **Dokumentanalyse** | Text aus PDFs (PDFKit) bzw. Texterkennung (Apple Vision OCR, Deutsch) → Abschnitte + Embeddings → Groq erkennt Fach, Themen, Fachbegriffe, Definitionen, Seitenbezüge, mögliche Prüfungsfragen und eine passende Grafik. |
| **Lernen** | Themen nach Fach, Lernstand pro Thema, Zusammenfassung, „einfacher/ausführlicher erklären“, Karteikarten, Selbsteinschätzung (Spaced Repetition), Quellen mit Seitenangabe. |
| **KI-Tutor** | RAG-Chat: durchsucht **zuerst deine Unterlagen** (hybride Suche auf dem Gerät), antwortet mit Quellen (Dokument + Seite). Fehlt etwas, folgt eine **klar gekennzeichnete Ergänzung aus dem Internet** (Wikipedia/DuckDuckGo). Erklärstile: Normal, „wie für 10-Jährige“, ausführlich, Prüfungsmodus. „Erkläre mir Seite 12“ wird erkannt. |
| **Quiz** | Themenquiz, Dokumentquiz, Prüfungssimulation (mit Timer und Note), Schwächen trainieren (erzeugt neue Übungen zu Wissenslücken), Schnelllernen. Fragetypen: Multiple Choice, Richtig/Falsch, Freitext (KI-Bewertung), Lückentext, Zuordnung, Reihenfolge. Die Schwierigkeit passt sich an. |
| **Lernsystem** | SM-2-Spaced-Repetition pro Thema, Fehlerprotokoll, Lernserie, Tagesziel, Statistiken, automatischer 5-Tage-Lernplan, KI-Empfehlungen auf dem Dashboard. |
| **Visualisierungen** | Native, animierte SwiftUI-Grafiken: Mitose (alle Phasen), Zellaufbau (Tier/Pflanze), Atommodell, Moleküle, Reaktionsgleichung, Kräftepfeile, Wurfbewegung (interaktiv), Funktionsgraph mit Nullstellen, Rechenweg Schritt für Schritt, Zeitstrahl, Ablauf, Kreislauf, Klimazonen, Balkendiagramm, Begriffsnetz. Die KI wählt nur eine Grafik, wenn sie zum Inhalt passt. |
| **Sync (optional)** | Konto und Synchronisierung zwischen Geräten über ein eigenes, kostenloses Supabase-Projekt. |
| **Design** | Natives SwiftUI, Dark/Light Mode, abgerundete Karten, Farbverläufe im Stil von Apple Intelligence, flüssige Animationen. |

Ohne Groq-Schlüssel läuft die App im **Offline-Modus**: Überschriften und Fachbegriffe werden lokal erkannt, Lückentext- und Multiple-Choice-Fragen entstehen direkt aus dem Text, und der Tutor zeigt passende Textstellen.

---

## IPA ohne Mac bauen (GitHub Actions)

1. Auf GitHub ein **neues Repository** anlegen (privat ist okay).
2. Den **Inhalt** dieses Ordners hochladen (im Browser: *Add file → Upload files*, alle Dateien und Ordner hineinziehen, auch `.github`). Achtung: Der Ordner `.github` ist unter Windows teils ausgeblendet. Prüfe nach dem Upload, dass `.github/workflows/build-ipa.yml` im Repo liegt.
3. Der Workflow **„Build IPA“** startet automatisch (Reiter **Actions**). Alternativ manuell: *Actions → Build IPA → Run workflow*.
4. Nach ca. 5–10 Minuten: Lauf öffnen → unten bei **Artifacts** → `Lumio-ipa` herunterladen → ZIP entpacken → `Lumio.ipa`.
5. Die IPA mit **SideStore** (oder AltStore/Sideloadly) installieren. SideStore signiert sie mit deiner Apple-ID.

Schlägt der Build fehl, zeigt der Schritt **„Fehlerauszug anzeigen“** die Compilerfehler. Das vollständige Log liegt im Artefakt `build-log`.

## Einrichtung in der App

1. Beim ersten Start Namen und **Groq-API-Schlüssel** eintragen. Den Schlüssel bekommst du kostenlos unter <https://console.groq.com/keys>.
2. Später änderbar unter **Home → ⚙︎ Einstellungen**: Schlüssel, Modelle (*Verfügbare Modelle laden*), Klassenstufe, Tagesziel, Darstellung und Webrecherche.
3. Standardmodell ist `openai/gpt-oss-120b`, für schnelle Bewertungen `openai/gpt-oss-20b`. Groq schaltet Modelle regelmäßig ab (2026 z. B. `llama-3.3-70b-versatile`, `llama-4-scout` und `compound`). Meldet die App „Modell nicht verfügbar“, wählst du in den Einstellungen einfach ein anderes Modell aus der geladenen Liste.
4. *Optional:* Ein **Vision-Modell** eintragen. Dann werden Grafiken und Tabellen auf Fotos zusätzlich von der KI beschrieben. Ohne Vision-Modell übernimmt Apple Vision (OCR) die Texterkennung auf dem Gerät.

### Optional: Konto & Synchronisierung (Supabase)

Siehe [docs/SUPABASE.md](docs/SUPABASE.md). Kurzfassung: kostenloses Projekt anlegen, `supabase/schema.sql` im SQL-Editor ausführen, dann URL und *anon key* in der App eintragen und registrieren.

## Sicherheit

- **Keine API-Schlüssel im Code oder Repository.** Der Groq-Schlüssel liegt nur in der iOS-Keychain des Geräts (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
- Alle Verbindungen laufen über HTTPS (TLS).
- Dokumente werden im App-Container mit `FileProtection.complete` gespeichert, also verschlüsselt, solange das Gerät gesperrt ist.
- Bei Sync: Supabase-Auth (E-Mail/Passwort). Row-Level-Security sorgt dafür, dass jeder Nutzer nur seine eigenen Daten und Dateien sieht.
- Texterkennung und Dokumentensuche (Embeddings, BM25) laufen lokal. An Groq gehen nur die Textausschnitte, die für die jeweilige Anfrage nötig sind.

## Projektstruktur

```
Lumio/
├─ project.yml                 XcodeGen-Definition (erzeugt das Xcode-Projekt)
├─ .github/workflows/          CI: unsignierte IPA + Unit-Tests
├─ Lumio/
│  ├─ App/                     App-Einstieg, Tab-Navigation
│  ├─ Models/                  SwiftData-Modelle (Dokument, Thema, Frage, Statistik …)
│  ├─ Services/
│  │  ├─ GroqClient.swift      Groq-API (Chat Completions, JSON-Modus, Rate-Limit-Retry)
│  │  ├─ DocumentProcessor     PDF-Parsing + OCR (Vision)
│  │  ├─ Retriever             RAG: Chunking, Embeddings, BM25-Hybrid-Suche
│  │  ├─ ProcessingService     Analyse-Pipeline mit Warteschlange
│  │  ├─ StudyAI               Prompts: Analyse, Quiz, Bewertung, Grafiken, Erklärungen
│  │  ├─ TutorService          Chat: Unterlagen zuerst, dann Web
│  │  ├─ WebResearch           Wikipedia + DuckDuckGo (ohne Schlüssel)
│  │  ├─ QuizEngine            Quizrunden, adaptive Schwierigkeit, Auswertung
│  │  ├─ LearningEngine        SM-2, Lernserie, Empfehlungen, Lernplan
│  │  └─ SyncService           Supabase-Auth, Storage, Snapshot-Sync
│  ├─ Design/                  Theme, Karten, Ringe, Chips, Markdown
│  ├─ Features/                Home, Lernen, Tutor, Quiz, Bibliothek, Visuals, Einstellungen
│  └─ Resources/               App-Icon, Farben
├─ LumioTests/                 Unit-Tests (Parser, SM-2, Quizlogik, Suche)
├─ supabase/schema.sql         Datenbank + Storage-Regeln
├─ scripts/test-groq.sh        Groq-Schlüssel und Modelle testen
└─ docs/                       Architektur, API-Doku, Supabase-Anleitung
```

Mehr Details in [docs/ARCHITEKTUR.md](docs/ARCHITEKTUR.md).

## Lokal mit Mac (optional)

```bash
brew install xcodegen
xcodegen generate
open Lumio.xcodeproj
```

Voraussetzungen: Xcode 16 oder neuer, iOS 17+.
