# Temporärer Standorttest für INTERPOLAR v2.3.0

Dieser Branch dient dem einmaligen Messlauf für #1583 auf der lokalen Datenbankkopie. Nach Abschluss der Untersuchung kann der Branch gelöscht werden.

## Messlauf starten

Im INTERPOLAR-Hauptverzeichnis auf dem Testrechner ausführen. Voraussetzung sind der konfigurierte Analyse-Batch für v2.3.0, Python 3 und Docker-Zugriff. Für eine eindeutige Messung andere Datenbankjobs während des Laufs pausieren.

```sh
git fetch origin &&
git switch 1583-temp-site-test-v2.3.0 &&
git pull --ff-only &&
docker compose build r-env &&
docker compose up -d cds_hub &&
./R-dataprocessor/measure-batch.sh
```

Der Wrapper prüft die Messrechte automatisch und startet anschließend den konfigurierten Batch. Bei einem fehlenden Zugriff nennt er die nötige Abhilfe.

## Ergebnis ansehen

Am Ende zeigt der Wrapper den Pfad zu `batch-messbericht.csv`. Der Bericht liegt unter `outputLocal/dataprocessor/batch-messung/<Lauf>/`. Die Spalte `temp_mib` zeigt den gleichzeitig belegten temporären Plattenplatz, `duration_s` die Dauer des Schritts. Bericht, Messreihe und Analyseausgaben bleiben auf dem Testrechner.

Bei einem Messabbruch kennzeichnet `batch_exit = -1` den Teilbericht in `batch-messbericht.csv`. Er enthält die bis dahin gemessenen Werte.
