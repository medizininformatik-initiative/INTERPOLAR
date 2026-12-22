# Snapshots erstellen und verwenden

Der Standardablauf ist **Rohsnapshot → Pseudonymisierung → Broad-Consent-Auswahl**.
Dateien liegen unter `Snapshots/`; die zugehörigen Datenbanken heißen `ip_<Snapshotname>`
und sind schreibgeschützt.

- [Quickstart](#quickstart)
- [Vorhandene Snapshots verwenden](#vorhandene-snapshots-verwenden)
- [Consent-Auswertung ohne Snapshot-Erzeugung prüfen](#consent-auswertung-ohne-snapshot-erzeugung-prüfen)
- [Depseudonymisierung im DIZ](#fhir-pseudonyme-aus-einer-datei-lokal-zurückordnen)
- [Probleme beheben](#probleme-beheben)
- Hintergründe: [Pseudonymisierung](Database_Snapshot_Pseudonymization.md) ·
  [Broad-Consent-Regeln](Database_Snapshot_Broad_Consent.md)

## Quickstart

Im INTERPOLAR-Hauptverzeichnis ausführen. `snap01` ist ein frei wählbarer Name;
Datum und Dateiendung werden ergänzt. Der Docker-Compose-Service `cds_hub` muss laufen;
für einen Rohsnapshot wird die Datenbank `cds_hub_db` verwendet.
Snapshotnamen bestehen aus Buchstaben, Zahlen und Unterstrichen. Groß- und
Kleinschreibung bleibt erhalten und muss bei Folgeaufrufen übereinstimmen.

```bash
# Nur Rohsnapshot
./ip-snapshot.sh create snap01

# Rohsnapshot und pseudonymisierten Snapshot erzeugen
./ip-snapshot.sh create snap01 --with-pseudonymized

# Zusätzlich daraus den Broad-Consent-Snapshot erzeugen
./ip-snapshot.sh create snap01 --with-broad-consent
```

Der letzte Befehl erzeugt beispielsweise:

```text
Snapshots/snap01_20260915.sql.gz
Snapshots/snap01_20260915_pseud.sql.gz
Snapshots/snap01_20260915_pseud_broad_consent.sql.gz
```

Bei der ersten Pseudonymisierung oder neuen Standortwerten kann der Prozess zum
Ergänzen von `Input-Repo/pseudo_mapping.xlsx` anhalten. Die leeren Zellen in
`PSEUDONYM` ausfüllen und denselben Befehl erneut starten. Vorhandene Zuordnungen
für spätere Läufe beibehalten.

### Input-Repo einbinden und Pseudonymisierung fortsetzen

Für die Snapshot-Pseudonymisierung das gesamte lokale `Input-Repo` beschreibbar
in den R-Container einbinden. Im `r-env`-Service in `docker-compose.yml` den
bisherigen WP7-Mount durch den Elternordner-Mount ersetzen:

```yaml
- ./Input-Repo:/src/Input-Repo
```

Dabei muss lokal `Input-Repo/INTERPOLAR-WP7` vorhanden sein. Bei einem externen
Input-Repo den lokalen Pfad zu dessen Elternordner entsprechend anpassen;
das Containerziel bleibt `/src/Input-Repo`. Nur den WP7-Unterordner einzubinden
reicht nicht aus, da die Mappingdatei direkt unter `Input-Repo/pseudo_mapping.xlsx`
liegt. Derselbe Mount muss auch für manuell gestartete Data-Processor-Module
im verwendeten Compose-Service gelten.

`INPUT_REPO_PATH` darf weiterhin auf `./Input-Repo/INTERPOLAR-WP7` zeigen oder
auf `./Input-Repo`. Wenn eine Mappingdatei mit bestehenden Zuordnungen im
WP7-Unterordner liegt, diese nach der Mount-Änderung und vor dem nächsten Aufruf
einmalig nach `Input-Repo/pseudo_mapping.xlsx` verschieben. Ist keine vorhanden,
wird sie beim nächsten Lauf mit fehlenden Zuordnungen erzeugt.

Ein gemeldeter Pfad wie `/src/Input-Repo/pseudo_mapping.xlsx` liegt im Container.
Bei obigem Mount ist die Datei lokal unter `Input-Repo/pseudo_mapping.xlsx`
zugänglich. Ist sie dort nicht sichtbar, Mount und lokalen Input-Pfad prüfen.
Das Snapshot-Skript ergänzt den Elternordner-Mount automatisch, wenn der
konfigurierte lokale Input-Pfad vorhanden ist.

Wenn der Rohsnapshot bereits existiert, muss er nicht erneut gebaut werden:

```bash
./ip-snapshot.sh list
./ip-snapshot.sh pseudonymize snap01_20260915
```

Den tatsächlichen Rohsnapshotnamen aus `list` ohne `.sql.gz` verwenden. Nach dem
Ausfüllen der Mappingdatei denselben `pseudonymize`-Befehl erneut ausführen.

Optional vor der Pseudonymisierung Consents aktualisieren:
`R-cdstoolchain/consent_config_example.toml` nach `consent_config.toml` im selben
Verzeichnis kopieren und FHIR-Zugangsdaten eintragen. Ohne Serveradresse bleibt
der Snapshot-Consent erhalten. Details: [Consent-Aktualisierung](Database_Snapshot_Pseudonymization.md#consent-aktualisierung).

Vor einer Weitergabe das erzeugte Ergebnis auf die vorgesehenen
Pseudonymisierungs- und Consent-Regeln prüfen. Ein Rohsnapshot enthält Originaldaten.

## Vorhandene Snapshots verwenden

Snapshotnamen immer ohne `.sql.gz` angeben. Mit `list` die vorhandenen Namen prüfen:

```bash
./ip-snapshot.sh list
./ip-snapshot.sh pseudonymize snap01_20260915
./ip-snapshot.sh create-broad-consent snap01_20260915_pseud
```

`create-broad-consent` benötigt eine aktivierte Quelldatenbank. Pseudonymisierung
und BC-Erzeugung lassen ihre Datenbanken bereits aktiviert zurück. Eine andere
Snapshot-Datei lässt sich bei Bedarf aktivieren:

```bash
./ip-snapshot.sh activate snap01_20260915
./ip-snapshot.sh deactivate snap01_20260915
./ip-snapshot.sh delete snap01_20260915
```

`deactivate` entfernt die aktivierte Datenbank, die Datei bleibt erhalten.
`delete` löscht die Snapshot-Datei; die genauen Optionen zeigt `./ip-snapshot.sh --help`.
Mit `--docker-mode compose|swarm` wird die Docker-Aufrufvariante gewählt
(Standard: Auto-Erkennung mit Fallback auf compose); `-y`/`--yes` beantwortet
alle Rückfragen mit "ja".

Die BC-Auswahl verwendet die Consent-Daten eines normalen oder pseudonymisierten
Snapshots. Bei einer normalen Quelle enthält das Ergebnis weiterhin Originaldaten.

## Consent-Auswertung ohne Snapshot-Erzeugung prüfen

```bash
./ip-snapshot.sh review-broad-consent snap01_20260915_pseud
```

Der Prüflauf zeigt Patientenzulassung, Consent-Provisionen und erlaubte
Datenzeiträume unter `outputLocal/broad_consent_review`.

Die BC-Erzeugung schreibt Zusammenfassung und Maskierungsnachweise unter
`outputLocal/broad_consent_snapshot`. `--consent-details` ergänzt die
patientenbezogenen Detailberichte. Inhalt und Dateinamen stehen unter
[BC-Prüfberichte](Database_Snapshot_Broad_Consent.md#prüfberichte).

## Probleme beheben

| Meldung oder Situation | Vorgehen |
|---|---|
| Pseudonymzuordnungen fehlen | Angegebene `pseudo_mapping.xlsx` ergänzen, Befehl wiederholen. |
| Mappingdatei ist lokal nicht sichtbar | Gesamtes `Input-Repo` beschreibbar nach `/src/Input-Repo` einbinden; siehe [Mount und Fortsetzung](#input-repo-einbinden-und-pseudonymisierung-fortsetzen). |
| Mappingdatei wird im alten Verzeichnis gefunden | Die vorhandene Datei nach `Input-Repo/pseudo_mapping.xlsx` verschieben; vorhandene Zuordnungen erhalten. |
| Eingabedatei fehlt oder wird mehrfach gefunden | `INPUT_REPO_PATH` in `R-dataprocessor/dataprocessor_config.toml` und die gemeldeten Fundstellen prüfen. |
| Quelle für BC nicht aktiviert | Mit `list` prüfen und den gewünschten Snapshot mit `activate` laden. |
| Hinweise zur Datenanreicherung | Im genannten Bericht nachsehen. Nicht umgerechnete Laborwerte behalten Originalwert und Quelleinheit. |
| BC meldet widersprüchliche technische IDs | Die aggregierte Konfliktdiagnose im angegebenen Log prüfen; insbesondere prüfen, ob der Quelldump in eine leere Datenbank eingespielt wurde. |
| Zu hoher Speicherbedarf | `--chunk-size` verkleinern; Standard sind 5.000 Zeilen. |
| Ein späterer Schritt bricht ab | Bereits fertige Snapshots bleiben erhalten. Pseudonymisierung oder `create-broad-consent` separat erneut starten. |

Den Logpfad nennt der Prozess am Ende. Für die Weitergabe muss der gesamte
Befehl einschließlich Export erfolgreich sein; eine `COMPLETE`-Datei bestätigt
nur die Fertigstellung der Consent-Detailberichte.

## Auswertungen auf Snapshots

Manuelle Data-Processor-Projekte wählen die Datenbank über ihre lokale
`database.toml`; Vorlage: `R-dataprocessor/submodules/manual_start/database_example.toml`.
Optional kann die Datenbank für einen einzelnen Lauf beim Docker-Aufruf übergeben
werden:

```bash
docker compose run --rm --no-deps r-env Rscript R-dataprocessor/StartDataProcessor.R statistical-reports db-name=ip_snap01_20260915_pseud
```

`db-name=<Datenbankname>` überschreibt für das ausgewählte manuelle Submodul
`DB_NAME` aus dessen `database.toml`, auch wenn dieser Wert dort leer ist. Ohne
`db-name` gilt unverändert der TOML-Wert. Die Datei wird nicht verändert;
die übrigen Verbindungseinstellungen werden wie bisher übernommen. Die
projektbezogene `database.toml` muss weiterhin vorhanden sein. Die verwendete
Datenbank wird nach erfolgreicher Prüfung protokolliert. Bei mehreren benannten
Quellen muss zusätzlich `database-source=<name>` die zu überschreibende Quelle
festlegen.

Ohne CLI-Übergabe mindestens `DB_NAME` setzen. Standardmäßig werden pseudonymisierte Snapshots
akzeptiert; andere kompatible Datenbanken erfordern `--force`.

Ein älterer Snapshot führt zu einer Versionswarnung, ein neuerer wird abgelehnt.
Ob eine Auswertung ein älteres Schema unterstützt, hängt von ihren benötigten
Views und Spalten ab.

## FHIR-Pseudonyme aus einer Datei lokal zurückordnen

Für alle Anfragen müssen zwei zusammengehörige Snapshots aktiviert sein.
Beim Aufruf steht zuerst der Rohsnapshot und danach der daraus erzeugte
pseudonymisierte Snapshot. Die Auswahl erfolgt ausdrücklich durch das DIZ.
Die Namen werden ohne `ip_` und ohne `.sql.gz` angegeben. Beide Datenbanken
müssen die Ansicht `db2dataprocessor_out.v_db_parameter` mit derselben
`release_version` bereitstellen. In der zweiten Datenbank muss außerdem
`database_content_type` den Wert `pseudonymized_snapshot` haben. Fehlen diese
Angaben in einem älteren pseudonymisierten Snapshot, muss aus dem zugehörigen
Rohsnapshot ein kompatibler Snapshot neu erzeugt werden. Die Pseudonyme der
Anfrage müssen zum verwendeten Regelstand passen.

Bei einem lokalen Build nach dem Update zuerst `docker compose build r-env`
ausführen. Der folgende Aufruf startet im Projektverzeichnis.

```sh
./ip-snapshot.sh depseudonymize snap01_20260915 snap01_20260915_pseud
```

### Anfragen vorbereiten

Fehlt `outputLocal/snapshot_depseudonymization/queries.csv`, legt der erste
Aufruf eine Vorlage mit der Kopfzeile an und endet mit einem Hinweis und
Exit-Code 1. Nach dem Befüllen muss der Befehl erneut ausgeführt werden. Die Datei
muss in UTF-8 gespeichert sein und Semikolons als Trennzeichen verwenden.
Jede Anfrage steht in einer eigenen Zeile.

Das Beispiel enthält eine Patienten-ID, zwei Encounter-IDs und eine Referenz
auf denselben Patienten. Vor der Suche müssen die synthetischen Werte durch
die gesuchten Pseudonyme ersetzt werden.

```csv
table;column;pseudonym
patient;pat_id;c78d920ac0b3028038845c8e52ee852f
encounter;enc_id;48fa8d16d100327c82ffd1b27ac4a838
encounter;enc_id;bb8d677b27aa2e1f4d1e7ae9997ab09a
encounter;enc_patient_ref;Patient/c78d920ac0b3028038845c8e52ee852f
```

In `table` steht der Basisname ohne `v_` und ohne Versionssuffix. Bei
Referenzen gehört das Präfix zum Suchwert. Nach dem Speichern startet
derselbe Befehl die Suche. Alle Werte einer Tabellen- und Spaltenkombination
werden gemeinsam gesucht. Ein ungültiger Auftrag bricht den Lauf ab.

### Fallbezogene Originaldaten auswählen

Für einen Fallexport muss die vierte Spalte `scope` ergänzt werden.
`case` ist für `encounter;enc_id` verfügbar. `value`, ein leeres Feld oder
eine Datei ohne vierte Spalte lösen nur die bisherige Wertsuche aus.
Das Beispiel fordert zwei Fallexporte und eine Rückzuordnung der Patienten-ID an.

```csv
table;column;pseudonym;scope
encounter;enc_id;48fa8d16d100327c82ffd1b27ac4a838;case
encounter;enc_id;bb8d677b27aa2e1f4d1e7ae9997ab09a;case
patient;pat_id;c78d920ac0b3028038845c8e52ee852f;value
```

Für einen pseudonymisierten Broad-Consent-Snapshot wird dessen Name als
zweiter Snapshot angegeben.

```sh
./ip-snapshot.sh depseudonymize snap01_20260915 snap01_20260915_pseud_broad_consent
```

Ausgangspunkt ist die pseudonymisierte FHIR-Encounter-ID eines Haupt- oder
Teilkontakts. Eine REDCap-Record-ID allein reicht dafür nicht aus.
Die Auswahl verwendet die aktuellen Versionen (`v_*_last_version`) beider
Snapshots. Der Hauptfall ergibt sich aus `enc_main_encounter_calculated_ref`.
Die Patientenzuordnung und die berechnete Fallreferenz müssen übereinstimmen.
Ein Zeitfenster oder eine Patienten-ID allein genügt nicht.

Jeder exportierte Fall erhält einen Ordner mit dem angefragten
Encounter-Pseudonym. Für die erste Anfrage im Beispiel ist das
`outputLocal/snapshot_depseudonymization/cases_ip_*/48fa8d16d100327c82ffd1b27ac4a838/`.
Bei wiederholter Fallanfrage mit demselben Pseudonym erhalten die weiteren
Ordner den Zusatz `_1`, `_2` usw. Die Spalte `case_folder` der Ergebnisdatei
enthält den genauen Ordnernamen und bleibt ohne Export leer.

Im Fallordner liegt eine CSV pro belegter Tabelle mit allen Spalten der
zugehörigen Rohzeilen. Dazu gehören Patient, Haupt- und Teilkontakte sowie
fallbezogene Diagnosen, Beobachtungen, Prozeduren, diagnostische Berichte,
Leistungsanforderungen und Medikationsdaten. Referenzierte Locations und
Medications einschließlich referenzierter Bestandteile werden über ihre
logischen IDs in der aktuellen Version aufgelöst. Andere Fälle und rein
patientenbezogene Daten wie Consents werden nicht mit ausgegeben.

Nur im gewählten pseudonymisierten Snapshot enthaltene technische IDs kommen
infrage. Auch bei Broad Consent enthalten die ausgewählten Rohzeilen jedoch
die **unveränderten Originalspalten**, einschließlich möglicherweise zuvor
maskierter Referenzen. Die Berechtigung für diesen Umfang muss vor dem Aufruf
vorliegen. Der Export bleibt lokal im DIZ. Der Docker-Prozess verwendet die
Benutzer- und Gruppen-ID des aufrufenden Kontos.

Sobald mindestens eine Zeile `case` anfordert, enthält die Ergebnisdatei
die beiden zusätzlichen Spalten `case_status` und `case_folder`. Bei zwei
erfolgreichen Exporten sieht das Ergebnis zum obigen Beispiel so aus.

```csv
request;table;column;status;patient_status;original_value;patient_id;case_status;case_folder
1;encounter;enc_id;unique;unique;demo-encounter-1;demo-patient-1;selected;48fa8d16d100327c82ffd1b27ac4a838
2;encounter;enc_id;unique;unique;demo-encounter-2;demo-patient-1;selected;bb8d677b27aa2e1f4d1e7ae9997ab09a
3;patient;pat_id;unique;unique;demo-patient-1;demo-patient-1;not_requested;
```

Der Export setzt für die Ausgangsanfrage `status=unique` und
`patient_status=unique` voraus. Bei `status=partial` bleiben die geprüften
Einzelwerte erhalten, der Fallexport erhält aber `case_status=unresolved`.

| Wert | Bedeutung |
| --- | --- |
| `selected` | Die ausgewählten Zeilen wurden exportiert. Der Status trifft keine Aussage zur klinischen Vollständigkeit. |
| `partial` | Für einzelne ausgewählte Zeilen fehlt die technische ID im Rohsnapshot. Die übrigen Zeilen wurden exportiert. |
| `unresolved` | Kein Export, etwa bei mehrdeutigem Ausgangstreffer, fehlendem Patienten oder fehlendem Hauptkontakt. |
| `not_requested` | Für diese Anfrage war nur die Wertsuche vorgesehen. |

### Ergebnisdatei lesen

Das Terminal zeigt den Pfad zur neuen `results_ip_*.csv` im selben lokalen
Verzeichnis. Das folgende Ergebnis gehört zum ersten Beispiel mit vier
Anfragen ohne `scope`. Beide Encounter gehören zum selben Patienten.

```csv
request;table;column;status;patient_status;original_value;patient_id
1;patient;pat_id;unique;unique;demo-patient-1;demo-patient-1
2;encounter;enc_id;unique;unique;demo-encounter-1;demo-patient-1
3;encounter;enc_id;unique;unique;demo-encounter-2;demo-patient-1
4;encounter;enc_patient_ref;unique;unique;Patient/demo-patient-1;demo-patient-1
```

Die Spalte `request` nummeriert die Anfragen ab 1 ohne Kopfzeile. Doppelte
Anfragen behalten eigene Nummern. Mehrere Treffer stehen unter derselben
Nummer in mehreren Zeilen. Ohne Treffer bleiben die ID-Felder leer.
Bei Anfrage 4 enthält `original_value` die vollständige Referenz und
`patient_id` nur die FHIR-Patienten-ID.

Für einen neuen Auftrag muss die Eingabedatei ersetzt werden. Frühere
Ergebnisse bleiben erhalten. Alle Dateien dürfen nur für Berechtigte im
DIZ zugänglich sein. Bei Swarm muss derselbe lokale Ordner im Dienst unter
`/src/outputLocal/snapshot_depseudonymization` eingebunden sein.

### Trefferstatus und Grenzen

Beide Datenbanken werden ausschließlich lesend geöffnet. Die Suche prüft
den Datenbanktyp und die Übereinstimmung der Release-Versionen. Sie sucht
das Pseudonym in der angegebenen Spalte des pseudonymisierten Snapshots.
Bei einem Treffer in `encounter.enc_id` dient die technische `encounter_id`
als Schlüssel für die entsprechende Rohzeile. Nur die so gefundenen Werte
werden mit der ursprünglichen Regel erneut pseudonymisiert und einzeln
mit dem jeweiligen Suchwert verglichen.

Fehlt die technische ID im Rohsnapshot, überspringt die Suche diese Zeile.
Das gilt für alle unterstützten Ressourcen, auch für nachgeladene Consents.
Der Status bezieht sich jeweils auf eine Anfrage.

- `missing_raw_row` bedeutet, dass zu keinem der gefundenen Treffer eine Rohzeile vorliegt.
- `partial` bedeutet, dass nur ein Teil der Rohzeilen vorliegt. Alle geprüften
  Treffer bleiben erhalten. Der Patientenstatus bezieht sich nur auf diese Treffer.
- `not_found` bedeutet, dass bereits im pseudonymisierten Snapshot kein Treffer vorliegt.

Nur bei fehlenden Rohzeilen entsteht neben der Ergebnisdatei eine lokale
`missing_ids_ip_*.csv` mit demselben Dateinamenssuffix. Jede fehlende technische
ID steht pro Anfrage einmal im Protokoll. Ein Beispiel für Anfrage 2 folgt.

```csv
request;table;column;technical_id_column;technical_id
2;encounter;enc_id;encounter_id;91
```

Stimmt der Vergleich einer vorhandenen Rohzeile nicht überein oder liefert
die technische ID mehrere Rohzeilen, bricht der Auftrag ab. Es gibt keine
automatische Suche über alle Rohwerte. Ohne passenden Index kann PostgreSQL
die pseudonymisierte Tabelle dennoch vollständig durchsuchen.

Das Terminal zeigt die verfügbaren Versionsangaben. Historische Zeilen mit
demselben Originalwert werden zusammengefasst. Unterschiedliche Originalwerte
oder Patientenzuordnungen werden nicht stillschweigend auf einen Treffer reduziert.
Bei Medication und Location ist kein Patientenbezug erforderlich; fehlende
Patientenbeziehungen oder fehlende Patienten im Rohsnapshot werden sonst als
`missing_relationship` gemeldet. Die erste Version unterstützt direkte, in den
FHIR-Metadaten beschriebene Patientenbeziehungen. Nicht unterstützte Beziehungen
führen zu einem Fehler.

`unique` bedeutet einen Originalwert und `multiple` mehrere Originalwerte. Der separate Patientenstatus
unterscheidet `unique`, `multiple`, `missing_relationship` und `not_applicable`.
`keep` liefert `unchanged`; Mappingregeln und verlustbehaftete Regeln liefern
`unsupported_rule`. Gemischte Regeln mit solchen Aktionen werden ebenfalls
abgelehnt. Mapping-Pseudonyme sind zunächst nicht Teil dieses Vorgangs.

Das DIZ verantwortet Berechtigung und lokale Weitergabe. INTERPOLAR-Version,
Table Descriptions und wirksame Konfiguration müssen dem Pseudonymisierungslauf
entsprechen. Die angezeigte Quellversion allein beweist diese Übereinstimmung
nicht. Bei fehlenden Treffern deshalb auch Quelle und Regelstand prüfen.
Der Einstieg initialisiert keine normale Modulprotokollierung und erzeugt
keine dauerhafte vollständige Zuordnungstabelle.
