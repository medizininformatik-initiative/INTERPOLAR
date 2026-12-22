# Offene fachliche Fragen

## FAS 4, 4.1 und 4.2

FAS 4 ergänzt FAS 2.2 um mindestens ein algorithmisch berechnetes MRP und
mindestens eine retrolektive Bewertung im Status `Complete`. Beide gehören
zur ersten abgeschlossenen MedA im ersten bekannten IP-Aufenthalt. Die Bewertung
darf ein anderes MRP derselben MedA betreffen und später abgeschlossen worden sein.

Für FAS 4.1 beziehungsweise 4.2 muss ein berechnetes MRP derselben MedA selbst
eine abgeschlossene Bewertung haben. Für 4.1 zählt „MRP nicht bestätigt“ mit
„MRP sachlich richtig, aber klinisch nicht relevant“. Für 4.2 zählen beide
Bestätigungsvarianten. Ein Fall kann über unterschiedliche MRPs in beide
Untergruppen fallen.

## TRS und RES

Für TRS zählt die Krankenhausaufnahme vom 01.01.2023 bis einschließlich
31.12.2026 in der Projektzeitzone. Der erste bekannte IP-Aufenthalt bestimmt
die Station. Die Aufnahmegrenzen gelten ausschließlich für die Krankenhausaufnahme.
TRS umfasst die verfügbaren Fälle der Broad-Consent-Datenbank, die die allgemeinen
Kohortenkriterien erfüllen. RES verwendet die Zeit- und Fallgrenzen von CRS B.

## Offene fachliche Entscheidungen

Wird zusätzlich zu den Fallzahlen je eGFR-Wertebereich eine Verteilung der
einzelnen Messwerte benötigt?

Die Präsenzzeilen für LOINC und ATC verwenden die aktuellen Nenner.
Die überarbeiteten Zählregeln aus der Arbeitsvorlage v14 sind noch nicht umgesetzt.

## Auswertungsumfang

Alle sieben FAS werden für BS, CRS A, CRS B, TRS und RES berechnet, einschließlich
leerer Kombinationen. BS/CRS A/CRS B stammen aus der regulären Datenbank,
TRS/RES ausschließlich aus der ausgewählten Broad-Consent-Datenbank.
RES übernimmt die Zeit- und Fallgrenzen von CRS B.

# Verbindliche Berechnungsregeln

- **Labor-LOINC:** Der allgemeine Block berücksichtigt alle Laborcodes im
  LOINC-Format. Der INTERPOLAR-Block berücksichtigt davon nur die Codes im
  quantitativen WP7-Mapping. Beide Blöcke prüfen die UCUM-Einheit und die
  mit dem Befund gelieferten Referenzgrenzen nach denselben Regeln.
  Ohne verwendbare Grenze bleibt offen, ob ein Wert normal oder auffällig ist.
- **eGFR vorhanden:** Bei bestimmbarem Zeitraum zählt jeder Fall in N. Mindestens
  ein numerischer eGFR-Wert mit gültiger UCUM-Einheit zählt als Ja. Kein Befund
  oder ausschließlich unbrauchbare Befunde zählen als Nein. Nur ein fehlender
  oder ungültiger Zeitraum zählt als Missing.
- **Endständige ICD- und OPS-Codes:** Bei bestimmbarem Zeitraum zählt ein
  Fall ohne Code als Nein. Liegen Codes vor, muss sich bei mindestens einem
  die Endständigkeit prüfen lassen. Andernfalls zählt der Fall als Missing.
  Für alle OPS-Kapitel gilt dieselbe Bezugsgruppe. Für ein Ja muss mindestens
  ein endständiger Code zum jeweiligen Kapitel gehören.
- **Dialyse und enterale Ernährung:** Bei bestimmbarem Zeitraum zählt ein
  passendes OPS-Präfix als Ja. Ohne Treffer zählt der Fall als Nein, auch
  wenn kein OPS-Code vorliegt. Die Endständigkeit spielt hier keine Rolle.
- **Zeitraum:** Ist der Zeitraum für eine dieser Ja/Nein-Fragen unbekannt
  oder liegt das Ende vor dem Beginn, zählt der Fall als Missing.
- **ICD-Diagnosegrundlage:** Dreizeichen-Zählung und Charlson verwenden alle
  interpretierbaren ICD-Diagnosen unabhängig von der Endständigkeit.
- **Ernährung, OPS `8-015.y`:** Gültiger Code mit wörtlichem `y`; die vereinbarte
  Präfixsuche einschließlich Untercodes bleibt bestehen.
- **Alterszeilen je Geschlecht, lokal 27/32/37:** N umfasst die Fälle des jeweiligen
  Geschlechts mit verwertbarem Alter innerhalb der Auswertungsgruppe. Der
  geschlechtsübergreifende Nenner steht separat in der Gesamtauswertung.
