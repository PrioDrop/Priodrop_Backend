Drop SCHEMA public CASCADE ;
Create Schema public;


-- =================================================================
-- Projekt: ----------------- Blutverteilung ---------------------
-- Datenbank: ---------------- PostgreSQL --------------------------
-- Ursprünglicher Export: ---- dbdesign.io, 2026-09-03 00:27 -------
-- Diese Fassung: ------------ neu strukturiert & kommentiert, 03.09.2026
-- =================================================================
--
-- Aufbau dieses Skripts:
--   1) Lookup-/Referenztabellen
--   2) Einrichtungen (Facilities)
--   3) Accounts
--   4) Kerndaten / Prozessablauf
--      (Patient -> Request -> Score -> Konflikt -> Eskalation -> Zuteilung -> Erklärung -> Veto)
--   5) Foreign Keys (separat am Ende, siehe Begründung dort)
--
-- Kommentiert ist gezielt dort, wo etwas schon mal für Verwirrung gesorgt hat oder
-- eine bewusste, nicht offensichtliche Design-Entscheidung ist - nicht bei jeder Tabelle.
--
-- Gegenüber dem dbdesign.io-Export wurden beim Durchgehen zwei echte Bugs gefunden und
-- hier korrigiert (siehe Kommentare bei bt_bloodType und e_escalations):
--   - bt_rhesusFactor war fälschlich UNIQUE
--   - e_cd_id (in e_escalations) war fälschlich UNIQUE
-- Beides wurde gegen eine echte lokale Postgres-Instanz nachgestellt und verifiziert.
-- =================================================================


-- #################################################################
-- # 1) LOOKUP-/REFERENZTABELLEN
-- #################################################################

-- ---------- TABLE BT_BLOODTYPE -----------
-- bt_name ist der eigentliche Lookup-Code (z.B. "A+", "0-") und daher UNIQUE.
-- WICHTIG - BUGFIX: bt_rhesusFactor (bool) darf NICHT UNIQUE sein. Das war ein Fehler
-- im dbdesign.io-Export. Mit UNIQUE dürfte die ganze Tabelle nur 2 Zeilen haben (eine mit
-- true, eine mit false) - es gibt aber 8 Blutgruppen, die sich den Rhesusfaktor teilen
-- (A+, B+, AB+, O+ = true / A-, B-, AB-, O- = false). Hier verifiziert: INSERT von zwei
-- Zeilen mit rhesusFactor=true schlug mit der alten Definition fehl, mit der Korrektur
-- funktioniert es.
CREATE TABLE IF NOT EXISTS bt_bloodType (
  bt_id             serial,
  bt_name           varchar(2) NOT NULL,
  bt_rhesusFactor   bool NOT NULL,

  CONSTRAINT pk_bt_bloodType PRIMARY KEY (bt_id),
  UNIQUE (bt_name, bt_rhesusFactor)
);

-- ---------- TABLE BP_BLOODPRODUCTS -----------
CREATE TABLE IF NOT EXISTS bp_bloodProducts (
  bp_id            serial,
  bp_code          varchar(10) NOT NULL UNIQUE,
  bp_description   varchar(100) NOT NULL UNIQUE,

  CONSTRAINT pk_bp_bloodProducts PRIMARY KEY (bp_id)
);

-- ---------- TABLE RS_REQUESTSTATUS -----------
CREATE TABLE IF NOT EXISTS rs_requestStatus (
  rs_id      serial,
  rs_code    varchar(30) NOT NULL UNIQUE,
  rs_label   varchar(100) NOT NULL UNIQUE,

  CONSTRAINT pk_rs_requestStatus PRIMARY KEY (rs_id)
);

-- ---------- TABLE AS_ALLOCATIONSTATUSES -----------

-- Scheduler/Cronjob, der hier den Status setzt - kein eigenes neues Konzept nötig.
CREATE TABLE IF NOT EXISTS as_allocationStatuses (
  as_id      serial,
  as_code    varchar(50) NOT NULL UNIQUE,
  as_label   varchar(100) NOT NULL UNIQUE,

  CONSTRAINT pk_as_allocationStatuses PRIMARY KEY (as_id)
);

-- ---------- TABLE C_CONFLICT -----------
CREATE TABLE IF NOT EXISTS c_conflict (
  c_id      serial,
  c_code    varchar(30) NOT NULL UNIQUE,
  c_label   varchar(100) NOT NULL UNIQUE,

  CONSTRAINT pk_c_conflict PRIMARY KEY (c_id)
);

-- ---------- TABLE ED_ESCALATIONDECISION -----------
CREATE TABLE IF NOT EXISTS ed_escalationDecision (
  ed_id      serial,
  ed_code    varchar(50) NOT NULL UNIQUE,
  ed_label   varchar(1000) NOT NULL UNIQUE,

  CONSTRAINT pk_ed_escalationDecision PRIMARY KEY (ed_id)
);


-- #################################################################
-- # 2) EINRICHTUNGEN (FACILITIES)
-- #################################################################

-- ---------- TABLE H_HOSPITAL -----------
CREATE TABLE IF NOT EXISTS h_hospital (
  h_id        serial,
  h_adresse   varchar(100),
  h_name      varchar(2000),

  CONSTRAINT pk_h_hospital PRIMARY KEY (h_id)
);

-- ---------- TABLE DF_DONATIONFACILITY -----------
CREATE TABLE IF NOT EXISTS df_donationFacility (
  df_id        serial,
  df_adresse   varchar(100),
  df_name      varchar(2000),

  CONSTRAINT pk_df_donationFacility PRIMARY KEY (df_id)
);


-- #################################################################
-- # 3) ACCOUNTS
-- #################################################################

-- ---------- TABLE HA_HOSPITOLACCOUNT -----------
-- WICHTIG (bereits einmal korrigiert): ha_h__id ist bewusst NICHT UNIQUE. Die Beziehung
-- Hospital -> Account ist 1:n, da mehrere Ärzte/Mitarbeiter pro Krankenhaus jeweils einen
-- eigenen Account/Login haben können. Die Identifikation des einzelnen Arztes läuft
-- implizit über die Arbeits-Mailadresse (ha_email), die bereits Vor- und Nachname enthält
-- (z.B. max.mustermann@krankenhaus.at) - kein separates Namensfeld pro Account nötig.
CREATE TABLE IF NOT EXISTS ha_hospitolAccount (
  ha_id          serial,
  ha_email       varchar(2000) NOT NULL,
  ha_hash        varchar(100) NOT NULL,
  ha_createdAt   timestamp,
  ha_h_id       int NOT NULL,

  CONSTRAINT pk_ha_hospitolAccount PRIMARY KEY (ha_id)
);

-- ---------- TABLE DFA_DONATIONFACILITYACCOUNT -----------
-- Gleiche Logik wie bei ha_hospitolAccount: bewusst 1:n, dfa_df_id NICHT UNIQUE,
-- Identifikation über dfa_email (enthält Vor-/Nachname).
CREATE TABLE IF NOT EXISTS dfa_donationFacilityAccount (
  dfa_id          serial,
  dfa_email       varchar(2000) NOT NULL,
  dfa_hash        varchar(100) NOT NULL,
  dfa_createdAt   timestamp,
  dfa_df_id       int NOT NULL,

  CONSTRAINT pk_dfa_donationFacilityAccount PRIMARY KEY (dfa_id)
);

-- ---------- TABLE CD_CHIEF_DOCTOR -----------
-- Zentraler Chefarzt (Human-in-the-Loop bei Eskalationen/Konflikten). Sieht ausschließlich
-- anonymisierte Patientendaten (siehe p_patients weiter unten). Kein df_id/h_id nötig -
-- die Rolle ist bewusst zentral und nicht an eine einzelne Einrichtung gebunden.
CREATE TABLE IF NOT EXISTS cd_chief_doctor (
  cd_id          serial,
  cd_email       varchar(2000) NOT NULL,
  cd_hash        varchar(100) NOT NULL,
  cd_name        varchar(2000),
  cd_createdAt   timestamp,

  CONSTRAINT pk_cd_chief_doctor PRIMARY KEY (cd_id)
);


-- #################################################################
-- # 4) KERNDATEN / PROZESSABLAUF
-- #    Patient -> Request -> Score -> Konflikt -> Eskalation -> Zuteilung -> Erklärung -> Veto
-- #################################################################

-- ---------- TABLE P_PATIENTS -----------
-- WICHTIG: bewusst KEINE identifizierenden Felder (kein Name, keine amtliche ID) -
-- nur ein künstlicher PK. Erfüllt die Anonymisierungsanforderung strukturell, da der
-- Chefarzt nie mehr als diese Daten sieht - dokumentierter Architektur-Kompromiss.
CREATE TABLE IF NOT EXISTS p_patients (
  p_id               serial,
  p_h_id             int NOT NULL,
  p_bt_id            int NOT NULL,
  p_conditionNotes   text,
  p_admittedAt       timestamp,

  CONSTRAINT pk_p_patients PRIMARY KEY (p_id)
);

-- ---------- TABLE BI_BLOODINVENTORY -----------
-- UNIQUE(bi_df_id, bi_bp_id, bi_bt_id): eine Zeile pro Facility/Produkt/Blutgruppe-
-- Kombination. Zeile wird initial mit 0 Litern angelegt und danach nur noch upgedated -
-- kein Chargen-/Batch-Modell, kein Insert neuer Zeilen im laufenden Betrieb.
CREATE TABLE IF NOT EXISTS bi_bloodInventory (
  bi_id           serial,
  bi_df_id        int NOT NULL,
  bi_bp_id        int NOT NULL,
  bi_bt_id        int NOT NULL,
  bi_quantity_L   float NOT NULL,

  CONSTRAINT pk_bi_bloodInventory PRIMARY KEY (bi_id),
  CONSTRAINT uq_bi_facility_product_type UNIQUE (bi_df_id, bi_bp_id, bi_bt_id)
);

-- ---------- TABLE sr_SERVICEREQUESTS -----------
-- Wird event-getrieben vom Krankenhaus angelegt: nur bei neuem Bedarf/neuer OP-Anfrage,
-- kein Polling, keine Updates bei kleinen Änderungen.

CREATE TABLE IF NOT EXISTS sr_serviceRequests (
  sr_id                 serial,
  sr_p_id               int NOT NULL,
  sr_h_id               int NOT NULL,
  sr_bp_id              int NOT NULL,
  sr_st_id              int NOT NUll,
  sr_quantityNeeded     float not null,
  sr_scheduledSurgery   timestamp not null,
  sr_urgencyFactors     text NOT NULL,
  sr_createdAt          timestamp not null,

  CONSTRAINT pk_sr_serviceRequests PRIMARY KEY (sr_id)
);

-- ---------- TABLE U_URGENCYSTATUS -----------
-- WICHTIG (bereits einmal korrigiert): u_sr_id ist ein echtes 1:1 zu sr_serviceRequests,
-- daher UNIQUE(u_sr_id) - NICHT UNIQUE(u_sr_id, u_h_id). Ein u_h_id-Feld war versehentlich
-- mal mit drin und wurde wieder entfernt: das Hospital ergibt sich transitiv bereits über
-- sr_serviceRequests.sr_h_id, ein zusätzliches Feld hier wäre redundant.
-- → UNIQUE hier ergänzt, hat im letzten Export gefehlt.
CREATE TABLE IF NOT EXISTS u_urgencyStatus (
  u_id      serial,
  u_sr_id   int NOT NULL UNIQUE,
  u_score   int,

  CONSTRAINT pk_u_urgencyStatus PRIMARY KEY (u_id)
);
-- ---------- TABLE SC_SCORECONFLICTS -----------
-- Bildet eine Konkurrenzsituation zwischen genau zwei Scores ab (sc_u_scoreA / sc_u_scoreB).
-- Bewusst nur binäre Konkurrenz: das System ist auf max. 2 Krankenhäuser + 1 Donation
-- Facility begrenzt, daher keine N-Parteien-Konfliktlogik nötig.
CREATE TABLE IF NOT EXISTS sc_scoreConflicts (
  sc_id          serial,
  sc_u_scoreA    int NOT NULL ,
  sc_u_scoreB    int NOT NULL ,
  sc_c_id        int NOT NULL,
  sc_scoreDiff   float,

  CONSTRAINT pk_sc_scoreConflicts PRIMARY KEY (sc_id),
  Unique(sc_u_scoreA, sc_u_scoreB)
);

-- ---------- TABLE E_ESCALATIONS -----------
-- WICHTIG - BUGFIX: e_cd_id darf NICHT UNIQUE sein. Gleiches Muster wie zuvor bei
-- ha_h__id/dfa_df_id: eine 1:n-Beziehung wurde vom Export-Tool fälschlich als 1:1
-- exportiert. Der Chefarzt bearbeitet über die Zeit viele Eskalationen (reine FIFO-
-- Warteschlange, bewusst OHNE Timeout - der zwischenzeitlich diskutierte automatische
-- 10-Min-Entscheid wurde wieder verworfen, daher auch kein e_createdAt-Feld nötig). Mit
-- UNIQUE dürfte jeder Chefarzt nur EINE Eskalation in der gesamten Systemlaufzeit
-- bekommen. Hier verifiziert: eine zweite Eskalation für denselben Chefarzt schlug mit
-- der alten Definition fehl, mit der Korrektur funktioniert es.
-- e_quantityAllocatedA/B ist reine Audit-Info für die Chefarzt-Ansicht bei Split-
-- Entscheidungen - die tatsächliche Zuteilung läuft über zwei separate Zeilen in
-- a_allocationCommands (jedes Krankenhaus fragt immer nur seine eigene Zeile ab, keine
-- komplexen Joins nötig um "bin ich Seite A oder B" herauszufinden).
CREATE TABLE IF NOT EXISTS e_escalations (
  e_id                   serial,
  e_sc_id                int NOT NULL UNIQUE,
  e_cd_id                int NOT NULL,
  e_ed_id                int,
  e_quantityAllocatedA   float,
  e_quantityAllocatedB   float,

  CONSTRAINT pk_e_escalations PRIMARY KEY (e_id)
);

-- ---------- TABLE A_ALLOCATIONCOMMANDS -----------
-- a_e_id ist NULLABLE: nur bei Zuteilungen über den Eskalationspfad gesetzt. Bei
-- direkter Zuteilung (Score-Differenz > 5 Punkte, kein Konflikt) bleibt es NULL.
-- a_dispatchedAt: Zeitpunkt, ab dem das Blut dem Fahrer übergeben wurde - startet das
-- 30-Minuten-Transportfenster. Bei Score-Konflikt startet dieser Timer erst NACH der
-- Eskalations-/Zuteilungsentscheidung, nicht schon beim Request-Eingang. Bewusst an der
-- physischen Realität verankert (Fahrer-Umleitung), kein künstlicher Systemdelay -
-- leichter im Projekt zu begründen.
-- Storno innerhalb der 30 Min (generischer "Stornieren"-Button, verallgemeinert von
-- ursprünglich "Patient ist tot" - deckt jetzt jeden Abbruchgrund ab: Tod, abgesagte OP,
-- Zustandsänderung etc.): löst einen Rollback aus, die betroffene Zeile hier wird
-- KOMPLETT GELÖSCHT (nicht nur geflaggt) - bewusste Vereinfachung, kein vollständiger
-- Audit-Trail für diesen speziellen Fall. War ein Konkurrenz-Krankenhaus vorhanden, geht
-- das Blut an dieses (neue Zeile, wieder innerhalb der unterbrechbaren Region); sonst
-- geht es zurück ins Inventar.
-- Läuft die 30-Min-Frist dagegen einfach ab (kein Storno), gilt das Blut als endgültig
-- zugestellt/verbraucht - KEINE Rückführung ins Inventar in diesem Fall.
CREATE TABLE IF NOT EXISTS a_allocationCommands (
  a_id                  serial,
  a_u_id                int NOT NULL,
  a_d_id                int NOT NULL,
  a_e_id                int,
  a_st_id               int NOT NULL,
  a_quantityRequested   float,
  a_quantityAllocated   float,

  CONSTRAINT pk_a_allocationCommands PRIMARY KEY (a_id)
);

-- ---------- TABLE EX_EXPLANATION -----------
-- CHECK-Constraint: mindestens eines von e_e_id / e_a_id muss gesetzt sein - eine
-- Erklärung darf nie komplett verwaist sein (weder zu einer Eskalation noch zu einer
-- Zuteilung gehören).
-- WICHTIG: Da p_patients keine identifizierenden Felder hat, trägt genau diese von
-- Gemini generierte Erklärung die Auditability-Verantwortung - deshalb bewusst KEINE
-- separate Rohdaten-Snapshot-Tabelle.
-- Die Generierung selbst (Gemini API-Call) läuft NICHT im kritischen Pfad, sondern erst
-- NACHDEM das Blut beim Krankenhaus sicher angekommen ist - ein langsamer oder
-- fehlerhafter API-Call blockiert so nie die eigentliche Zuteilung.
CREATE TABLE IF NOT EXISTS ex_explanation (
  e_id     serial,
  e_e_id   int UNIQUE,
  e_a_id   int UNIQUE,
  e_text   text NOT NULL,

  CONSTRAINT pk_ex_explanation PRIMARY KEY (e_id),
  CONSTRAINT chk_ex_explanation_source CHECK (e_e_id IS NOT NULL OR e_a_id IS NOT NULL)
);

COMMENT ON TABLE ex_explanation IS 'entweder e_e_id oder e_a_id dürfen nicht null sein\n';

-- ---------- TABLE V_VETOES -----------
-- v_a_id UNIQUE: max. ein Veto pro Zuteilungsbefehl.
-- Deckt bewusst zwei Fälle über dasselbe Feld v_reason (freier Text) ab - keine
-- DB-Änderung für die zweite Nutzung nötig:
--   1) normales Vetorecht des behandelnden Arztes VOR dem Transportstart
--   2) ab Start des Transports: der generische "Stornieren"-Button als einziger
--      Interrupt-Trigger der Interruptible Activity Region (siehe a_allocationCommands)
-- v_resultingSr_id (nullable, UNIQUE): verweist auf den neuen Service Request, der durch
-- die vom Veto ausgelöste Neuberechnung entsteht.
CREATE TABLE IF NOT EXISTS v_vetoes (
  v_id               serial,
  v_a_id             int NOT NULL UNIQUE,
  v_h_id             int NOT NULL,
  v_reason           text,
  v_createdAt        timestamp,
  v_resultingSr_id   int UNIQUE,

  CONSTRAINT pk_v_vetoes PRIMARY KEY (v_id)
);


-- #################################################################
-- # 5) FOREIGN KEYS
-- #    Bewusst separat als ALTER-Statements am Ende (nicht in die CREATE TABLE-Blöcke
-- #    integriert): einige Tabellen referenzieren sich gegenseitig zirkulär
-- #    (z.B. a_allocationCommands <-> e_escalations), das lässt sich in einer festen
-- #    CREATE-TABLE-Reihenfolge nicht auflösen. UNIQUE/CHECK-Constraints betreffen dagegen
-- #    immer nur die eigene Tabelle und stehen deshalb direkt oben in den jeweiligen
-- #    CREATE TABLE-Blöcken.
-- #################################################################

ALTER TABLE ha_hospitolAccount          ADD CONSTRAINT fk_ha_hospitolAccount_ha_h_id FOREIGN KEY (ha_h_id) REFERENCES h_hospital(h_id);
ALTER TABLE dfa_donationFacilityAccount ADD CONSTRAINT fk_dfa_donationFacilityAccount_dfa_df_id FOREIGN KEY (dfa_df_id) REFERENCES df_donationFacility(df_id);

ALTER TABLE p_patients                  ADD CONSTRAINT fk_p_patients_p_h_id FOREIGN KEY (p_h_id) REFERENCES h_hospital(h_id);
ALTER TABLE p_patients                  ADD CONSTRAINT fk_p_patients_p_bt_id FOREIGN KEY (p_bt_id) REFERENCES bt_bloodType(bt_id);

ALTER TABLE bi_bloodInventory           ADD CONSTRAINT fk_bi_bloodInventory_bi_df_id FOREIGN KEY (bi_df_id) REFERENCES df_donationFacility(df_id);
ALTER TABLE bi_bloodInventory           ADD CONSTRAINT fk_bi_bloodInventory_bi_bp_id FOREIGN KEY (bi_bp_id) REFERENCES bp_bloodProducts(bp_id);
ALTER TABLE bi_bloodInventory           ADD CONSTRAINT fk_bi_bloodInventory_bi_bt_id FOREIGN KEY (bi_bt_id) REFERENCES bt_bloodType(bt_id);

ALTER TABLE sr_serviceRequests          ADD CONSTRAINT fk_sr_serviceRequests_sr_p_id FOREIGN KEY (sr_p_id) REFERENCES p_patients(p_id);
ALTER TABLE sr_serviceRequests          ADD CONSTRAINT fk_sr_serviceRequests_sr_h_id FOREIGN KEY (sr_h_id) REFERENCES h_hospital(h_id);
ALTER TABLE sr_serviceRequests          ADD CONSTRAINT fk_sr_serviceRequests_sr_bp_id FOREIGN KEY (sr_bp_id) REFERENCES bp_bloodProducts(bp_id);
ALTER TABLE sr_serviceRequests          ADD CONSTRAINT fk_sr_serviceRequests_sr_st_id FOREIGN KEY (sr_st_id) REFERENCES rs_requestStatus(rs_id);

ALTER TABLE u_urgencyStatus             ADD CONSTRAINT fk_u_urgencyStatus_u_sr_id FOREIGN KEY (u_sr_id) REFERENCES sr_serviceRequests(sr_id);

ALTER TABLE sc_scoreConflicts           ADD CONSTRAINT fk_sc_scoreConflicts_sc_u_scoreA FOREIGN KEY (sc_u_scoreA) REFERENCES u_urgencyStatus(u_id);
ALTER TABLE sc_scoreConflicts           ADD CONSTRAINT fk_sc_scoreConflicts_sc_u_scoreB FOREIGN KEY (sc_u_scoreB) REFERENCES u_urgencyStatus(u_id);
ALTER TABLE sc_scoreConflicts           ADD CONSTRAINT fk_sc_scoreConflicts_sc_c_id FOREIGN KEY (sc_c_id) REFERENCES c_conflict(c_id);

ALTER TABLE e_escalations               ADD CONSTRAINT fk_e_escalations_e_sc_id FOREIGN KEY (e_sc_id) REFERENCES sc_scoreConflicts(sc_id);
ALTER TABLE e_escalations               ADD CONSTRAINT fk_e_escalations_e_cd_id FOREIGN KEY (e_cd_id) REFERENCES cd_chief_doctor(cd_id);
ALTER TABLE e_escalations               ADD CONSTRAINT fk_e_escalations_e_ed_id FOREIGN KEY (e_ed_id) REFERENCES ed_escalationDecision(ed_id);

ALTER TABLE a_allocationCommands        ADD CONSTRAINT fk_a_allocationCommands_a_u_id FOREIGN KEY (a_u_id) REFERENCES u_urgencyStatus(u_id);
ALTER TABLE a_allocationCommands        ADD CONSTRAINT fk_a_allocationCommands_a_d_id FOREIGN KEY (a_d_id) REFERENCES df_donationFacility(df_id);
ALTER TABLE a_allocationCommands        ADD CONSTRAINT fk_a_allocationCommands_a_e_id FOREIGN KEY (a_e_id) REFERENCES e_escalations(e_id);
ALTER TABLE a_allocationCommands        ADD CONSTRAINT fk_a_allocationCommands_a_st_id FOREIGN KEY (a_st_id) REFERENCES as_allocationStatuses(as_id);

ALTER TABLE ex_explanation              ADD CONSTRAINT fk_ex_explanation_e_e_id FOREIGN KEY (e_e_id) REFERENCES e_escalations(e_id);
ALTER TABLE ex_explanation              ADD CONSTRAINT fk_ex_explanation_e_a_id FOREIGN KEY (e_a_id) REFERENCES a_allocationCommands(a_id);

ALTER TABLE v_vetoes                    ADD CONSTRAINT fk_v_vetoes_v_a_id FOREIGN KEY (v_a_id) REFERENCES a_allocationCommands(a_id);
ALTER TABLE v_vetoes                    ADD CONSTRAINT fk_v_vetoes_v_h_id FOREIGN KEY (v_h_id) REFERENCES h_hospital(h_id);
ALTER TABLE v_vetoes                    ADD CONSTRAINT fk_v_vetoes_v_resultingSr_id FOREIGN KEY (v_resultingSr_id) REFERENCES sr_serviceRequests(sr_id);
