# "dataprocessor" - Analyse und Umwandung von Daten für das Frontend oder eine Ausleitung

Generell ist das Modul "dataprocessor" dazu gedacht, Daten zu transformieren und für eine Ausgabe im Frontend oder für eine Ausleitung zur Verfügung zu stellen.

Das Modul nutzt die im [Modul "cds2db"](../R-cds2db) typisierten Daten aus der Postgres-Datenbank, um Tabellen mit relevanten Patienten und Fallinformationen zu erstellen. Diese werden auch zurück in die Postgres-Datenbank geschrieben und anschließend über das [Modul "db2frontend"](../R-db2frontend) dem Frontend zur Verfügung gestellt.

## Submodule und manuelle Auswertungen auf einen Blick

Die folgenden Links führen zu den Anleitungen für Einrichtung und Ausführung.

| Modul oder Auswertung | Zweck | Ausführung |
| --- | --- | --- |
| [Study 1a](submodules/01_Study_1a/) | Patienten- und Falldaten für das Frontend bereitstellen. | Reguläre Toolchain |
| [MRP-Berechnung](submodules/02_MRP_Calculation/README.md) | Medikationsbezogene Probleme berechnen. | Reguläre Toolchain, abhängig von der Studienphase |
| [Datenqualitätsanalyse](submodules/manual_start/Database_Quality_Analysis/README.md) | Datenverfügbarkeit und Werteverteilungen prüfen. | Manuell |
| [MRP-Check](submodules/manual_start/MRP_Check/README.md) | MRPs für einen historischen Zeitraum auswerten. | Manuell |
| [Statistische Berichte](submodules/manual_start/Statistical_Reports/README.md) | Kennzahlen zu Fällen, Medikationsanalysen und MRPs erzeugen. | Manuell |
| [WP8-Export](submodules/manual_start/WP8_export/README.md) | Fallvignetten für die Prozessevaluation exportieren. | Manuell |
| [TOP-Studienanalyse](../TOP-Framework/README.md) | TOP-Algorithmen auf Studienfälle anwenden und einen aggregierten Bericht erzeugen. | Manuell, über das eigene TOP-Startskript |

## Konfiguration

Der Data Processor kann über die Datei [dataprocessor_config.toml](https://github.com/medizininformatik-initiative/INTERPOLAR/blob/main/R-dataprocessor/dataprocessor_config.toml) konfiguriert werden. Alle Parameter sind in der Datei durch Kommentare beschrieben.

### Datenbank für manuelle Projekte

Jedes manuell gestartete Projekt unter `submodules/manual_start` benötigt dabei
eine eigene `database.toml` in seinem Projektordner. Für neue Projekte
liegt unter `submodules/manual_start/database_example.toml` eine gemeinsame
Vorlage. Der darin absichtlich leere `DB_NAME` muss vor dem Start ausdrücklich gesetzt
werden. Alle übrigen Verbindungswerte werden aus der über
`PATH_TO_DB_CONFIG_TOML` referenzierten normalen Datenbankkonfiguration
übernommen. Ein nicht leerer Wert in der Projektdatei überschreibt den
zentralen Wert; fehlende oder leere optionale Werte ändern ihn nicht.

Der Ordner der manuellen Projekte wird read-only in den R-Container
eingebunden. Änderungen an `database.toml` erfordern deshalb keinen Neubau des
R-Images.

Die Datenbank wird vor Lock- und Versionsprüfung ausgewählt. Ohne zusätzliches
Argument starten manuelle Projekte nur auf pseudonymisierten Snapshot-Datenbanken,
die in `v_db_parameter` als `database_content_type = pseudonymized_snapshot`
markiert sind. Ist ein Lauf auf einer anderen kompatiblen Datenbank ausdrücklich
beabsichtigt, muss zusätzlich `--force` übergeben werden. Beispiel:

```console
docker compose run --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R mrp-check --force
```

Bei manuellen Projekten darf die in `v_db_parameter` gespeicherte
Datenbankversion älter als die verwendete INTERPOLAR-Version sein. Der Lauf wird
dann mit einer Warnung fortgesetzt, damit historische Snapshots auswertbar
bleiben. Eine neuere Datenbankversion wird weiterhin abgelehnt. Fehlen einer
Auswertung benötigte Views oder Spalten, meldet die konkrete Datenbankabfrage
die strukturelle Inkompatibilität.

### Dateinamen manueller Auswertungen

Nach einem erfolgreichen manuellen Modullauf erhalten die neu geschriebenen oder
überschriebenen Excel-, HTML-, CSV- und ZIP-Dateien in `reports`, `tables` und
`data` einen gemeinsamen Herkunftszusatz. Dies gilt für globale und lokale
Ausgaben, damit zusammengehörige Dateien zugeordnet werden können. Beispiel:

```text
<Berichtsname>_2026-11-12_12-30-00_toolchain-2.1.0_snap01_20260903_pseud.xlsx
```

Der Zeitstempel bezeichnet den Lauf in der INTERPOLAR-Zeitzone. Die Toolchain-Version
stammt aus `release-version.txt`. Bei einem Snapshot folgt der Snapshot-Name
entsprechend `ip-snapshot.sh list`. Bei einem Lauf auf der Live-Datenbank steht
`live` an dieser Stelle. Die gemeinsame Kohortenbeschreibung hängt beide
Snapshot-Namen an, zuerst Regulär und dann Broad Consent.

Die bisherigen Berichtsnamen bleiben als Präfix erhalten. CSV-Namen innerhalb
von ZIP-Archiven bleiben erhalten. Unveränderte Dateien früherer Läufe und
Ausgaben automatischer Submodule werden nicht umbenannt. Bei einem Fehler des
Submoduls wird kein Herkunftszusatz für einen abgeschlossenen Lauf vergeben.
Das Ausleitungs-ZIP liegt direkt unter `outputGlobal/dataprocessor/`.
Sein Name folgt dem Schema `<Submodul>_<Herkunftszusatz>.zip`. Lokale
Ausgaben liegen wie bisher unter `outputLocal/dataprocessor/`.

Das ZIP enthält `run_summary.csv` mit freigegebenen Schrittzeiten und einer
Zeile für den Gesamtlauf sowie `SHA256SUMS`. Bei einem fehlgeschlagenen Lauf
enthält das ZIP nur diese beiden Dateien. Die Kohortenbeschreibung behält im
ZIP ihre Quellordner und CSV-Namen bei.

Die endgültigen Pfade werden nach dem Umbenennen im Laufprotokoll ausgegeben.

### Anpassung der Codes für Körpergröße, -gewicht und BMI

Im Abschnitt "analyse" in der toml-Datei können die auf dem FHIR-Server verfügbaren Codes und Codesysteme für Körpergröße, -gewicht und BMI eingestellt werden. Es werden nur Observationen gefunden, die genau diese Codes enthalten.

### Debug-Option: Manueller Zeitstempel

Im Abschnitt "debug" kann manuell einen spezifischen Analyse Zeitstempel gesetzt werden.
Weitere Informationen stehen direkt in diesem Abschnitt in der toml-Datei. 

## Ausführung des Moduls

Das R-Skript [StartDataProcessor.R](https://github.com/medizininformatik-initiative/INTERPOLAR/blob/main/R-dataprocessor/StartDataProcessor.R) startet den Data Processor.

```console
docker compose run --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R
```

## Submodule

Submodule werden vom Data Processor anhand von Verzeichnis- und Dateikonventionen
geladen. Das Hauptpaket `dataprocessor` soll konkrete Submodule nicht fachlich
kennen. Ein Submodul-Ordner muss löschbar bleiben, ohne dass die Tests oder der
Start des Hauptpakets dadurch fehlschlagen.

Submodul-spezifische Implementierung und Tests gehören deshalb in das jeweilige
Submodul, üblicherweise in ein eigenes R-Subprojekt unterhalb des
Submodul-Ordners. Tests im Hauptpaket dürfen nur generische Loader- oder
Konventionslogik prüfen und sollen keine konkreten Submodule wie
`Database_Quality_Analysis`, `MRP_Check` oder andere namentlich voraussetzen.
