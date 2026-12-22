# Manuelle Auswertungen

## Analysen im Batch ausführen

Die Liste `analyses` in der [batch.toml](batch.toml) legt fest, welche Analysen der Batch nacheinander ausführt. Standardmäßig sind alle vier aktiviert:

- [Kohortenbeschreibung](Cohort_Description/) (`cohort-description`)
- [Statistische Berichte](Statistical_Reports/) (`statistical-reports`)
- [Datenqualitätsanalyse](Database_Quality_Analysis/) (`database-quality-analysis`)
- [MRP-Check](MRP_Check/) (`mrp-check`)

Zum Auslassen einzelner Analysen die entsprechenden Zeilen mit `#` auskommentieren. Alle folgenden Befehle im INTERPOLAR-Hauptverzeichnis ausführen.

1. **Snapshots prüfen.** PostgreSQL starten und prüfen, ob der pseudonymisierte Snapshot und der zugehörige Broad-Consent-Snapshot aktiviert sind.

   ```sh
   docker compose up -d cds_hub
   ./ip-snapshot.sh list
   ```

   Bei Bedarf den jeweiligen Snapshot mit `./ip-snapshot.sh activate <Snapshotname>` aktivieren. Den Snapshotnamen aus der Liste übernehmen.

2. **Beide Datenbanknamen einmal eintragen.** In der mitgelieferten [batch.toml](batch.toml) für jeden der beiden Abschnitte den tatsächlichen Datenbanknamen als `DB_NAME` eintragen.

   ```toml
   [sources.regular]
   DB_NAME = "ip_snap01_20261125_pseud"

   [sources.broad_consent]
   DB_NAME = "ip_snap01_20261125_pseud_broad_consent"
   ```

3. **Batch starten.**

   ```sh
   docker compose run --build --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R batch
   ```

4. **Ergebnisse abgeben.** Die ZIP-Dateien dieses Laufs aus `outputGlobal/dataprocessor/` in die Nextcloud hochladen. Die Dateien eines Laufs tragen denselben Zeitstempel. Mit der Standardauswahl und beiden Snapshots entstehen fünf ZIPs, davon zwei für die Datenqualitätsanalyse. Die Dateien unter `outputLocal/` bleiben am Standort.

### Plattenplatz und Laufzeit lokal messen

Für einen Messlauf mit der lokalen PostgreSQL-Kopie den konfigurierten Batch aus dem INTERPOLAR-Hauptverzeichnis starten:

```sh
./R-dataprocessor/measure-batch.sh
```

Der Aufruf benötigt Python 3 auf dem Docker-Rechner, das vorbereitete R-Image und den laufenden Compose-Dienst `cds_hub`. Das Skript prüft die Messzugriffe und startet den Batch in einem internen Netz mit der Datenbank. Unter `outputLocal/dataprocessor/batch-messung/<Lauf>/` liegen die Messreihe und in `analyse/` sämtliche Batchausgaben. Nur `batch-messbericht.csv` ist zur manuellen Freigabe vorgesehen. Er enthält Laufzeiten, die gleichzeitig gemessene Platzbelegung an der temporären Spitze und die Zeitpunkte mit dem geringsten freien Platz. PostgreSQL-Werte gelten für die gesamte lokale Instanz. Für den Vergleich andere Jobs auf dem Rechner pausieren.

Bei einem Messabbruch enthält `batch-messbericht.csv` die bisher gemessenen Werte. Die Spalte `batch_exit` kennzeichnet diesen Teilbericht mit `-1`.

### Weitere Hinweise

**Standortkonfiguration.** Der Batch verwendet die vorhandenen Einstellungen des Data Processors. In `R-dataprocessor/dataprocessor_config.toml` sind das Standortkürzel (`SITE_CODE`) und je Station in `PHASES_WARD_*` die Felder `ward_name`, `department`, `ward_type`, `phase_a_start`, `phase_b_start` und `phase_b_end` hinterlegt. Die Zugangsdaten stammen aus der bestehenden Datenbankkonfiguration. `INPUT_REPO_PATH` verweist auf das WP7-Eingaberepository.

**Laufstatus.** Jedes ZIP enthält den Status der Analyse in `run_summary.csv`. Schlägt ein Submodul fehl, läuft der Batch mit den übrigen bis zum Ende und meldet den Fehler. Das fehlgeschlagene Submodul anschließend mit korrigierter Modulkonfiguration einzeln starten. Alternativ die erfolgreichen Analysen in `batch.toml` auskommentieren und den Batch erneut starten. Die Logs liegen unter `outputLocal/dataprocessor/`.

Die [Übersicht der Submodule](../../README.md#submodule-und-manuelle-auswertungen-auf-einen-blick) verlinkt die Anleitungen für einzelne Analysen.

## Einzelberichte aus Ergebnis-ZIPs

Für [Kohortenbeschreibung](Cohort_Description/README.md),
[Datenqualitätsanalyse](Database_Quality_Analysis/README.md) und
[Statistical Reports](Statistical_Reports/README.md) gelten dieselben Aufrufe.

- Ein ZIP als erster Pfad erzeugt nur den Bericht für dieses ZIP.
- Ohne Pfad durchsucht das Skript den aktuellen Ordner. Ein direkt übergebener
  Ordner mit entpacktem Ergebnis hat Vorrang vor den ZIPs darin.
- Bei einer ZIP-Sammlung wählt das Skript für jeden direkten Unterordner den
  neuesten Lauf im gesamten Teilbaum. ZIPs direkt im Quellordner bilden
  eine eigene Gruppe. Maßgeblich ist der Zeitstempel im Dateinamen.
- `--latest` wählt ein einziges ZIP aus dem gesamten Verzeichnisbaum aus.
- `--all` verarbeitet alle passenden ZIPs.

Mit `--latest` und `--all` sucht das Skript auch in einem entpackten
Ergebnisordner nach ZIPs. Ein zweiter Pfad legt den Zielordner fest. Die
relativen Unterordner bleiben erhalten. Ohne Ziel steht jeder Einzelbericht
neben seinem ZIP. Ein erneuter Lauf ersetzt die gleichnamigen Berichte.

Bei gleicher Laufzeit entscheidet der alphabetisch letzte relative Pfad.
Wenn sich bei mehreren ZIPs ein Zeitstempel nicht bestimmen lässt, wähle das
gewünschte ZIP direkt aus oder verwende `--all`.

Bei mehreren Gruppen entsteht im Standardaufruf zusätzlich eine gemeinsame
Ansicht im Zielordner oder im Quellordner. Ist ein ZIP unlesbar, werden die
übrigen Berichte erstellt. Am Ende nennt das Skript die betroffenen Dateien.
