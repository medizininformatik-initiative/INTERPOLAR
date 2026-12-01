---
layout: default
title: Betrieb
---
_Work in progress_

# Betrieb der CDS Tool Chain
[//]: # (ToDo:Beschreibung)

## Aktualisierung der Upstream Docker Images

``docker compose pull``

## Befehl im Container aufrufen
### Extern
### Extern interaktiv
### Intern

## Manuelle Initialisierung der cds_hub_db Postgres Datenbank
Siehe [Install](https://medizininformatik-initiative.github.io/INTERPOLAR/Install).
```sh
docker compose exec -w /cds_hub-initdb.d cds_hub psql -U cds_hub_db_admin -d cds_hub_db -f ./start.sql
```

## Backup & Restore
Siehe [discussions/750](https://github.com/medizininformatik-initiative/INTERPOLAR/discussions/750).

## TOP-Studienanalyse auf einem Snapshot

Mit `./TOP-Framework/run-top-study.sh` werden die Studienfälle auf einer vorhandenen pseudonymisierten Snapshot-Datenbank analysiert. Einrichtung, Fortschrittsprotokolle und die Rückmeldung des DIZ sind in [TOP-Studienanalyse](TOP-Framework/README.md) beschrieben.

```sh
./TOP-Framework/run-top-study.sh
```

## Toolchain ohne REDCap

Für einen Betrieb ohne Frontend werden REDCap und MariaDB nicht benötigt.
Die REDCap-Installationsschritte und REDCap-Passwortdateien aus der
Installationsanleitung können dabei entfallen. Starten Sie die CDS_HUB-Datenbank
und bauen Sie die R-Umgebung (Datenbankinitialisierung weiterhin gemäß [Install](Install.md)):

```sh
docker compose up -d --build cds_hub
docker compose build r-env
./StartCDSToolChainWithVacuum.sh --withoutRedcap
```

`--withoutRedcap` überspringt die Initialisierung und beide Richtungen der
REDCap-Synchronisation. FHIR-Import und Datenverarbeitung laufen weiterhin.
Es wird keine REDCap-Konfiguration ausgewertet. Der Schalter kann auch beim
initialen Datenimport verwendet werden:

```sh
docker compose run --rm --no-deps r-env Rscript R-cdstoolchain/StartDataImport.R --withoutRedcap
```

Ohne diesen Schalter erwartet der R-Start weiterhin ein erreichbares REDCap.
Für einen Betrieb mit lokalem REDCap starten Sie die Dienste explizit über
`docker compose --profile redcap up -d --build`. Ein extern betriebenes REDCap
benötigt dieses Compose-Profil nicht.
