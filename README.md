# Salon Lockenwerk – Termin-App

- `index.html` – die ganze App (Kundenbuchung; Salonübersicht unter `#salon`)
- `supabase/schema.sql` – Datenbank, Zugriffsregeln und Buchungsfunktionen

## Einrichten
1. Supabase-Projekt anlegen (kostenlos), `supabase/schema.sql` im SQL-Editor ausführen.
2. Unter *Authentication* die Registrierung neuer Nutzer abschalten und ein Salon-Konto (E-Mail + Passwort) anlegen.
3. Dieses Konto freischalten: `insert into salon_admins (user_id) select id from auth.users where email = '…';`
4. In `index.html` oben `SUPABASE_URL` und `SUPABASE_KEY` (anon/publishable key) eintragen.
5. Seite veröffentlichen (z. B. GitHub Pages).

## Links
- Kunden: `https://…/`
- Salon: `https://…/#salon` (Anmeldung nötig)

## Datenschutz
Kunden lesen nie die Tabelle `bookings`, sondern nur `taken_slots()`, das ausschließlich Datum und Uhrzeit liefert.
Doppelbuchungen verhindert der Primärschlüssel von `booking_slots`, auch bei gleichzeitigen Buchungen von zwei Handys.
