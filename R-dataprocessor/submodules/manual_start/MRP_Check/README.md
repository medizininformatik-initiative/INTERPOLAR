# "MRP_Check" - Berechnung aller MRPs auf Daten aus der Vergangenheit

## Version 0.1 (01.12.2025)

### Funktion

Berechne alle MRP-Arten auf den Daten der Vergangenheit unabhängig von der Studienphase des Falls.
Voraussetzung ist, dass der Fall mind. eine Medikationsanalyse und [weitere Eigenschaften](https://github.com/medizininformatik-initiative/INTERPOLAR/discussions/1043) hat, die
ein MRP auslösen.

### Konfiguration

- Im Projektordner liegt eine `database.toml`. Ihr absichtlich leerer `DB_NAME`
  muss vor dem Start gesetzt werden. Weitere Verbindungswerte werden aus der
  normalen Datenbankkonfiguration geerbt. Nur nicht leere Projektwerte
  überschreiben sie. Die gemeinsame Vorlage für neue Projekte liegt unter
  `R-dataprocessor/submodules/manual_start/database_example.toml`. Ein
  Image-Neubau ist nach einer Änderung nicht erforderlich.
- abgefragter Zeitraum konfigurierbar über Start- und Enddatum als Argument
- fehlt das Startdatum, wird der früheste `phase_a_start` aller Stationen aus
  `PHASES_WARD_*` in der `dataprocessor_config.toml` verwendet
- fehlt das Enddatum, wird der späteste `phase_b_end` verwendet
- wie bei den statistischen Berichten werden die Phasengrenzen als Kalendertage
  verwendet; explizite `start-date`- und `end-date`-Argumente haben jeweils Vorrang
- fehlt für eine benötigte Grenze jeder gültige Konfigurationswert, bricht der
  Aufruf mit einem Hinweis auf das entsprechende Datumsargument ab
- Enddatum muss gleich dem Startdatum oder größer als dieses sein

### Ausführung

Aufruf des dataprocessors mit folgenden Argumenten:

-   `mrp-check`(=Name des Submoduls im Ordner manual_start, wobei Groß-/Kleinschreibung ignoriert wird und statt eine `_` auch ein `-` genutzt werden kann) als Argument anhängen

``` console
docker compose run --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R mrp-check
```

Ohne zusätzliches Argument startet `MRP_Check` nur auf einer pseudonymisierten
Snapshot-Datenbank. Für jede andere kompatible Datenbank ist bewusst zusätzlich
`--force` erforderlich.

-   optional Anpassung des Zeitraumes über die Argumente `start-date` und `end-date` mit Name=Wert (ohne Leerzeichen zwischen Name und Wert) und Wert im Format YYYY-MM-DD

``` console
docker compose run --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R mrp-check start-date=2025-09-01 end-date=2025-09-08
```

### Ergebnis

- `outputGlobal/dataprocessor/MRP_Check_*.zip` enthält die Excel-Datei `MRP_Check_Result_global_*.xlsx` mit durchnummerierten IDs und verschobenen Zeitangaben.
- `outputLocal/dataprocessor/reports/MRP_Check_*.zip` enthält die Excel-Datei `MRP_Check_Result_local_*.xlsx` mit den ursprünglichen FHIR- und REDCap-IDs.
