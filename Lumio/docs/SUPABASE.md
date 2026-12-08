# Konto & Synchronisierung mit Supabase (optional, kostenlos)

Ohne diese Einrichtung speichert Lumio alles nur lokal auf dem iPhone. Mit Supabase bekommst du ein Benutzerkonto, und Dokumente, Themen, Quizfragen und Lernfortschritt werden zwischen deinen Geräten synchronisiert.

## Einrichtung (ca. 5 Minuten)

1. Auf <https://supabase.com> kostenlos registrieren und **New project** anlegen (Region z. B. Frankfurt).
2. Links **SQL Editor** öffnen → Inhalt von `supabase/schema.sql` einfügen → **Run**.
   Das legt die Tabelle `lumio_snapshots` (mit Row-Level-Security) und den privaten Storage-Bucket `documents` an.
3. **Authentication → Sign In / Providers → Email**: aktiviert lassen. Wenn du die Bestätigungsmail sparen willst, kannst du *Confirm email* ausschalten.
4. **Project Settings → API**: die **Project URL** und den **anon public** Key kopieren.
5. In Lumio: **Home → ⚙︎ → Konto & Synchronisierung** → URL und anon key eintragen → **Registrieren**.

## So funktioniert der Sync

- Beim App-Start, beim Wechsel in den Hintergrund und per Knopf „Jetzt synchronisieren“.
- Originaldateien werden in `documents/<user-id>/` hochgeladen. Der Lernstand landet als JSON-Snapshot in `lumio_snapshots`.
- Beim Abgleich werden fehlende Einträge übernommen. Bei Themen gewinnt die zuletzt wiederholte Version, bei Statistiken der höhere Wert.
- Der *anon key* ist öffentlich gedacht. Die Sicherheit kommt aus der Anmeldung und den RLS-Regeln, nicht aus dem Schlüssel.
