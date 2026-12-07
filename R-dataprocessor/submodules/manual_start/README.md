# Manuelle Auswertungen

Die [Übersicht der Submodule und manuellen Auswertungen](../../README.md#submodule-und-manuelle-auswertungen-auf-einen-blick) verlinkt alle Anleitungen, einschließlich der [TOP-Studienanalyse](../../../TOP-Framework/README.md).

## Release-Batch

In `batch.toml` stehen die Analysen in der Reihenfolge, in der sie laufen.
Nicht benötigte Einträge können vor dem Start auskommentiert werden. Die
Datenbankkonfiguration der gewählten Analysen muss eingerichtet sein.

```sh
docker compose run --build --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R batch
```

Die ZIPs erfolgreicher Analysen und bei Fehlern die Übersicht
`batch_errors.csv` liegen direkt unter `outputGlobal/dataprocessor/reports/`. Die ZIP-Namen teilen sich
den Zeitstempel des Batch-Aufrufs.
Die übrigen Analysen laufen nach einem Fehler weiter. Logs und lokale
Ansichten liegen unter `outputLocal/dataprocessor/`.
Der Batch meldet am Ende einen Fehlerstatus, falls eine Analyse fehlgeschlagen
ist. Einzelaufrufe mit Submodulnamen verwenden ihre gewohnten Ausgabepfade.
