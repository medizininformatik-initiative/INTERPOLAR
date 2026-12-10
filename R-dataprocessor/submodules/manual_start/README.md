# Manuelle Auswertungen

Die [Übersicht der Submodule und manuellen Auswertungen](../../README.md#submodule-und-manuelle-auswertungen-auf-einen-blick) verlinkt alle Anleitungen, einschließlich der [TOP-Studienanalyse](../../../TOP-Framework/README.md).

## Release-Batch

In `batch.toml` stehen die Analysen in der Reihenfolge, in der sie laufen.
Voreingestellt sind Kohortenbeschreibung, statistische Berichte,
Datenqualitätsanalyse und MRP-Check. Der MRP-Check verwendet ohne Datumsargumente
den frühesten `phase_a_start` und den spätesten `phase_b_end` aus den
`PHASES_WARD_*`-Einstellungen der `dataprocessor_config.toml`. Sein Ergebnis
und seine Run-Summary stehen im eigenen Batch-ZIP.
Nicht benötigte Einträge können vor dem Start auskommentiert werden. Die
Datenbankkonfiguration der gewählten Analysen muss eingerichtet sein.

```sh
docker compose run --build --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R batch
```

Die Datenbanknamen können zentral in `batch.toml` unter `[sources.regular]`
und `[sources.broad_consent]` gesetzt werden. Pro Quelle gilt die Reihenfolge:
CLI-Argument, nicht leerer Batch-Datenbankname, `database.toml` des Submoduls.
Ein einzelner CLI-Override ändert nur die betreffende Quelle. Broad Consent wird
nur an Analysen weitergereicht, die diese Quelle unterstützen.

Die optionalen Verbindungswerte entsprechen der `database_example.toml`:
`DB_HOST`, `DB_PORT`, `DB_DATAPROCESSOR_USER` und `DB_DATAPROCESSOR_PASSWORD`.
Nicht leere Batch-Werte überschreiben die entsprechende Modulkonfiguration;
leere oder fehlende Werte behalten deren Werte bzw. die geerbte normale
Datenbankkonfiguration. CLI-Datenbanknamen ändern diese Verbindungswerte nicht.
Batch-Overrides gelten nur für diesen Lauf. Einzelaufrufe lesen `batch.toml`
nicht; die `database.toml` der Submodule werden nicht verändert.

Mit `db-name=` lässt sich die reguläre Datenbank für den Batch angeben.
`broad-consent-db-name=` wählt zusätzlich die Broad-Consent-Datenbank für die
Kohortenbeschreibung. Die Verbindungsparameter stehen weiterhin in der
Datenbankkonfiguration.

```sh
docker compose run --build --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R batch db-name=ip_regular_pseud broad-consent-db-name=ip_bc_pseud
```

Die ZIPs liegen direkt unter `outputGlobal/dataprocessor/` und teilen
sich den Zeitstempel des Batch-Aufrufs. Jedes ZIP enthält `run_summary.csv`
mit freigegebenen Schrittzeiten und einer Gesamtlaufzeile sowie
`SHA256SUMS`. Bei einem Fehler enthält das ZIP der betroffenen Analyse nur
diese beiden Dateien. Die übrigen Analysen laufen weiter. Logs und lokale
Ansichten liegen unter `outputLocal/dataprocessor/`.

Der Batch meldet am Ende einen Fehlerstatus, falls eine Analyse fehlgeschlagen
ist. Einzelaufrufe mit Submodulnamen verwenden dieselben Ausgabepfade und
enthalten ebenfalls eine Run-Summary.
