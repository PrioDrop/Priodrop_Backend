-- =================================================================
-- Projekt: ----------------- PrioDrop (Blutverteilung) -----------
-- Datenbank: ---------------- PostgreSQL --------------------------
-- Inhalt: ------------------- synthetische Testdaten --------------
-- Passt zu: ----------------- ../blutverteilung_ddl.sql -----------
-- =================================================================
--
-- Einspielen in DataGrip:
--   1) ../blutverteilung_ddl.sql ausführen (setzt das Schema neu auf)
--   2) diese Datei komplett ausführen
--   Auf einer schon befüllten DB bricht diese Datei beim ersten INSERT ab (doppelte IDs) –
--   dann einfach Schritt 1 wiederholen.
--
-- Testkonten (je eins pro Rolle, E-Mails wie auf der Login-Seite im Mockup),
-- Passwort für alle Konten: PrioDrop2026!
--   Arzt Krankenhaus A       arzt@krankenhaus-a.de
--   Arzt Krankenhaus B       arzt@krankenhaus-b.de
--   Personal                 personal@blutspende.de
--   Chefarzt                 chefarzt@blutspende.de
-- Weitere Konten (gleiches Passwort): thomas.berger@krankenhaus-a.de, sophie.mayer@krankenhaus-b.de,
-- eva.wolf@blutspende.de
-- Gespeichert ist nur der bcrypt-Hash ($2b$, 60 Zeichen, jeder mit eigenem Salt).
--
-- Alle Zeitpunkte hängen an CURRENT_DATE (Tag des Einspielens). Dadurch liegen die OP-Termine
-- der offenen Fälle immer in der Zukunft, egal wann die Daten eingespielt werden.
--
-- Scores: P = 70 * S + 30 * T (Pflichtenheft Kap. 4.4), auf 2 Nachkommastellen.
-- Achtung: u_score ist im DDL ein int, Postgres rundet die Scores beim Einfügen auf ganze Zahlen.
-- Mit u_score numeric(5,2) bleiben die zwei Nachkommastellen erhalten.
-- Die KI-Einzelbewertungen stehen als Kommentar bei u_urgencyStatus und im Text von ex_explanation.
-- In sc_scoreConflicts ist Seite A immer die Anfrage von Krankenhaus A.
--
-- Fälle (Patienten-IDs wie in den Mockups, P-0412 = p_id 412):
--   F1  Thrombozytenkonzentrat 0+   Differenz > 5, Krankenhaus B behält das Blut, OP vorbei (geliefert)
--   F2  Erythrozytenkonzentrat B+   Differenz <= 5, Chefarzt teilt die Menge auf (Kann-Ziel)
--   F3  Erythrozytenkonzentrat 0+   Notfall: OP in <= 24 h, höherer Score gewinnt trotz Differenz <= 5
--   F4  Frischplasma B+             Differenz <= 5, Chefarzt gibt B das Blut, obwohl der Score niedriger ist
--   F5  Erythrozytenkonzentrat B-   zwei Anfragen von Krankenhaus A, früherer OP-Termin gewinnt (kein Veto)
--   F6  Frischplasma 0+             Krankenhaus A storniert, Krankenhaus B rückt nach
--   F7  Erythrozytenkonzentrat 0-   offener Auftrag beim Chefarzt, Differenz 0,42 (Fall aus dem Mockup)
--   F8  Thrombozytenkonzentrat A+   Veto von Krankenhaus A mit neuen Symptomen, Neubewertung gewinnt
--   F9  Erythrozytenkonzentrat A-   Differenz 22,90: 1 schweres Symptom schlägt 6 leichte
--   F10 Erythrozytenkonzentrat A+   direkte Zuteilung ohne Konkurrenz
--   F11 Thrombozytenkonzentrat 0-   kein passendes Blut (krankenhausinterne Lösung)
--   F12 Frischplasma AB-            offener Auftrag beim Chefarzt wegen KI-Ausfall (keine Punkte)
--   F3, F4 und F9 sind die Rechenbeispiele aus Pflichtenheft Kap. 4.6.
-- =================================================================


-- #################################################################
-- # 1) LOOKUP-/REFERENZTABELLEN
-- #################################################################

INSERT INTO bt_bloodType (bt_id, bt_name, bt_rhesusFactor) VALUES
  (1, '0',  false),
  (2, '0',  true),
  (3, 'A',  false),
  (4, 'A',  true),
  (5, 'B',  false),
  (6, 'B',  true),
  (7, 'AB', false),
  (8, 'AB', true);

INSERT INTO bp_bloodProducts (bp_id, bp_code, bp_description) VALUES
  (1, 'EK',  'Erythrozytenkonzentrat'),
  (2, 'TK',  'Thrombozytenkonzentrat'),
  (3, 'FFP', 'Frischplasma');

-- Stand einer Anfrage ("Meine Anfragen")
INSERT INTO rs_requestStatus (rs_id, rs_code, rs_label) VALUES
  (1, 'offen',         'Offen'),
  (2, 'zugeteilt',     'Zugeteilt'),
  (3, 'unterlegen',    'Unterlegen'),
  (4, 'beim_chefarzt', 'Beim Chefarzt'),
  (5, 'storniert',     'Storniert'),
  (6, 'kein_bestand',  'Kein passendes Blut verfügbar');

-- Stand einer Zuteilung; "entzogen" = Blut ging nach Konflikt oder Veto an eine andere Anfrage
INSERT INTO as_allocationStatuses (as_id, as_code, as_label) VALUES
  (1, 'zugeteilt', 'Zugeteilt'),
  (2, 'geliefert', 'Geliefert'),
  (3, 'storniert', 'Storniert'),
  (4, 'entzogen',  'Entzogen');

-- Konfliktart = Grund der Übergabe beim Chefarzt
INSERT INTO c_conflict (c_id, c_code, c_label) VALUES
  (1, 'punktedifferenz', 'Punktedifferenz'),
  (2, 'ki_ausfall',      'KI-Ausfall'),
  (3, 'veto',            'Weiteres Veto');

INSERT INTO ed_escalationDecision (ed_id, ed_code, ed_label) VALUES
  (1, 'full_a', 'Ganze Menge an Anfrage A'),
  (2, 'full_b', 'Ganze Menge an Anfrage B'),
  (3, 'split',  'Menge auf beide Anfragen aufgeteilt');


-- #################################################################
-- # 2) EINRICHTUNGEN
-- #################################################################

INSERT INTO h_hospital (h_id, h_adresse, h_name) VALUES
  (1, 'Ahornweg 12, 1100 Wien',   'Krankenhaus A'),
  (2, 'Birkenallee 5, 1210 Wien', 'Krankenhaus B');

INSERT INTO df_donationFacility (df_id, df_adresse, df_name) VALUES
  (1, 'Eschenplatz 3, 1030 Wien', 'Blutspendeeinrichtung');


-- #################################################################
-- # 3) ACCOUNTS
-- #################################################################
-- Pro Einrichtung mehrere Konten (1:n), Identifikation über die E-Mail.

INSERT INTO ha_hospitolAccount (ha_id, ha_email, ha_hash, ha_createdAt, ha_h_id) VALUES
  (1, 'arzt@krankenhaus-a.de',           '$2b$12$Gx7TgeQFDcPS0YXoic4YUO5xkoqjT07kmYgA4BYIFAs8DQSZx9hxq', CURRENT_DATE - 14 + TIME '08:00', 1),
  (2, 'thomas.berger@krankenhaus-a.de',  '$2b$12$SH5ye6cJ9sU86ZHe0TECZ.ldGCSiqpE3uKhpbMsjGdSANB1CjD4aO', CURRENT_DATE - 14 + TIME '08:05', 1),
  (3, 'arzt@krankenhaus-b.de',           '$2b$12$44RngxrWxKNH2c0bm34Qc.DqIzsn2U0yFLJr4l23WTYvzbdQeDUTi', CURRENT_DATE - 14 + TIME '08:10', 2),
  (4, 'sophie.mayer@krankenhaus-b.de',   '$2b$12$tOOvu3sZS4Ak/.B5VPFHjOZtfWBQr.bS5Iaw.1QwISHeBXN3ru6x2', CURRENT_DATE - 14 + TIME '08:15', 2);

INSERT INTO dfa_donationFacilityAccount (dfa_id, dfa_email, dfa_hash, dfa_createdAt, dfa_df_id) VALUES
  (1, 'personal@blutspende.de',  '$2b$12$8aiE/bJEZEY1eZ3HNqlQ.eaoCBfEjjcrI8WEvdVruqjvPwoibNjTm', CURRENT_DATE - 14 + TIME '08:20', 1),
  (2, 'eva.wolf@blutspende.de',  '$2b$12$6Zqdy//ZgrfG3jW53DD2K.xAaEPC2OVNRl/GSWvZYdIAR/UiNX9HO', CURRENT_DATE - 14 + TIME '08:25', 1);

INSERT INTO cd_chief_doctor (cd_id, cd_email, cd_hash, cd_name, cd_createdAt) VALUES
  (1, 'chefarzt@blutspende.de',  '$2b$12$2NjPvHMiNnJ1QUjZ3L5dEu2i9MnpfjxnWvPu4g65LLo2RY1hjE2Ea', 'Prof. Dr. Anna Brandt', CURRENT_DATE - 14 + TIME '08:30');


-- #################################################################
-- # 4) BLUTBESTAND
-- #################################################################
-- Eine Zeile pro Blutprodukt und Blutgruppe (Mengen wie im Mockup "Blutbestand", in Litern).
-- Aktueller Stand nach allen Fällen unten: EK 0- reicht nicht für beide Anfragen aus F7
-- (0,6 + 0,8 L), TK 0- ist leer (F11).
INSERT INTO bi_bloodInventory (bi_id, bi_df_id, bi_bp_id, bi_bt_id, bi_quantity_L) VALUES
  -- Erythrozytenkonzentrat
  ( 1, 1, 1, 1, 1.0),   -- 0-
  ( 2, 1, 1, 2, 6.0),   -- 0+
  ( 3, 1, 1, 3, 2.0),   -- A-
  ( 4, 1, 1, 4, 9.0),   -- A+
  ( 5, 1, 1, 5, 3.0),   -- B-
  ( 6, 1, 1, 6, 5.0),   -- B+
  ( 7, 1, 1, 7, 1.0),   -- AB-
  ( 8, 1, 1, 8, 0.0),   -- AB+
  -- Thrombozytenkonzentrat
  ( 9, 1, 2, 1, 0.0),   -- 0-
  (10, 1, 2, 2, 4.0),   -- 0+
  (11, 1, 2, 3, 1.0),   -- A-
  (12, 1, 2, 4, 3.0),   -- A+
  (13, 1, 2, 5, 2.0),   -- B-
  (14, 1, 2, 6, 3.0),   -- B+
  (15, 1, 2, 7, 0.0),   -- AB-
  (16, 1, 2, 8, 1.0),   -- AB+
  -- Frischplasma
  (17, 1, 3, 1, 3.0),   -- 0-
  (18, 1, 3, 2, 8.0),   -- 0+
  (19, 1, 3, 3, 2.0),   -- A-
  (20, 1, 3, 4, 7.0),   -- A+
  (21, 1, 3, 5, 1.0),   -- B-
  (22, 1, 3, 6, 4.0),   -- B+
  (23, 1, 3, 7, 1.0),   -- AB-
  (24, 1, 3, 8, 2.0);   -- AB+


-- #################################################################
-- # 5) KERNDATEN / PROZESSABLAUF
-- #################################################################

-- ---------- P_PATIENTS -----------
-- Nur künstliche ID, keine Namen, keine SVNR.
INSERT INTO p_patients (p_id, p_h_id, p_bt_id, p_conditionNotes, p_admittedAt) VALUES
  ( 390, 1, 2, 'Leberzirrhose mit Ösophagusvarizen'                    , CURRENT_DATE - 3 + TIME '11:00'),
  ( 395, 1, 6, 'Ulkusblutung, endoskopisch versorgt'                   , CURRENT_DATE - 6 + TIME '22:40'),
  ( 398, 1, 3, 'Sturz aus großer Höhe, Polytrauma'                     , CURRENT_DATE - 1 + TIME '08:50'),
  ( 400, 1, 5, 'Gelockerte Hüftprothese, Wechsel-OP geplant'           , CURRENT_DATE - 1 + TIME '07:00'),
  ( 401, 1, 2, 'Kniegelenksersatz geplant, Thrombozytopenie'           , CURRENT_DATE - 7 + TIME '10:00'),
  ( 409, 1, 5, 'Spinalkanalstenose, Wirbelsäulen-OP geplant'           , CURRENT_DATE - 2 + TIME '08:00'),
  ( 412, 1, 1, 'Gastrointestinale Blutung, Hb-Abfall'                  , CURRENT_DATE - 3 + TIME '14:00'),
  ( 418, 1, 4, 'Akute Leukämie, Port-Implantation geplant'             , CURRENT_DATE - 2 + TIME '16:00'),
  ( 421, 1, 7, 'Gerinnungsstörung, Blutung nach Eingriff'              , CURRENT_DATE - 1 + TIME '18:30'),
  ( 427, 1, 2, 'Verkehrsunfall, instabile Beckenfraktur'               , CURRENT_DATE - 3 + TIME '07:45'),
  ( 433, 1, 6, 'Lebertumor, Teilresektion geplant'                     , CURRENT_DATE - 3 + TIME '09:00'),
  (1143, 2, 2, 'Aortenklappenstenose, Klappenersatz geplant'           , CURRENT_DATE - 2 + TIME '07:30'),
  (1150, 2, 3, 'Chronische Anämie in Abklärung'                        , CURRENT_DATE - 2 + TIME '13:00'),
  (1155, 2, 6, 'Zustand nach Darmresektion, Nachblutung'               , CURRENT_DATE - 7 + TIME '08:00'),
  (1162, 2, 2, 'Lymphom unter Chemotherapie'                           , CURRENT_DATE - 7 + TIME '15:10'),
  (1170, 2, 4, 'Leukämie unter Chemotherapie'                          , CURRENT_DATE - 5 + TIME '10:00'),
  (1175, 2, 6, 'Sepsis mit Verbrauchskoagulopathie'                    , CURRENT_DATE - 3 + TIME '23:30'),
  (1185, 2, 4, 'Coxarthrose, Hüftoperation geplant'                    , CURRENT_DATE - 1 + TIME '08:00'),
  (1188, 2, 1, 'Zustand nach Bauch-OP, Nachblutung'                    , CURRENT_DATE - 4 + TIME '09:00'),
  (1190, 2, 1, 'Verdacht auf Leukämie, Knochenmarkpunktion geplant'    , CURRENT_DATE - 1 + TIME '11:00'),
  (1196, 2, 2, 'Akute Magenblutung'                                    , CURRENT_DATE - 3 + TIME '06:20'),
  (1201, 2, 7, 'Akute Blutung unter Antikoagulation'                   , CURRENT_DATE - 1 + TIME '19:50');

-- ---------- SR_SERVICEREQUESTS -----------
-- sr_id in Eingangsreihenfolge. Anfrage 20 ist die neue Anfrage aus dem Veto in F8.
INSERT INTO sr_serviceRequests
  (sr_id, sr_p_id, sr_h_id, sr_bp_id, sr_st_id, sr_quantityNeeded, sr_scheduledSurgery, sr_urgencyFactors, sr_createdAt) VALUES
  -- F1: P-1162 Thrombozytenkonzentrat 0+, zugeteilt
  ( 1, 1162, 2, 2, 2, 0.3, CURRENT_DATE - 4 + TIME '09:00', 'Akute Schleimhautblutung unter Chemotherapie, Thrombozyten 9.000/µl', CURRENT_DATE - 6 + TIME '08:00'),
  -- F1: P-0401 Thrombozytenkonzentrat 0+, unterlegen
  ( 2,  401, 1, 2, 3, 0.3, CURRENT_DATE - 4 + TIME '11:30', 'Thrombozyten 35.000/µl vor geplanter Knie-OP, vereinzelte Petechien', CURRENT_DATE - 6 + TIME '09:30'),
  -- F2: P-0395 Erythrozytenkonzentrat B+, zugeteilt
  ( 3,  395, 1, 1, 2, 0.8, CURRENT_DATE - 3 + TIME '10:00', 'Hämoglobin 6,9 g/dl nach Ulkusblutung', CURRENT_DATE - 5 + TIME '10:00'),
  -- F2: P-1155 Erythrozytenkonzentrat B+, zugeteilt
  ( 4, 1155, 2, 1, 2, 0.6, CURRENT_DATE - 3 + TIME '10:30', 'Postoperative Nachblutung, Hämoglobin 7,4 g/dl', CURRENT_DATE - 5 + TIME '10:30'),
  -- F3: P-1196 Erythrozytenkonzentrat 0+, zugeteilt
  ( 5, 1196, 2, 1, 2, 1.0, CURRENT_DATE - 2 + TIME '14:00', 'Akute Magenblutung', CURRENT_DATE - 3 + TIME '08:00'),
  -- F3: P-0427 Erythrozytenkonzentrat 0+, unterlegen
  ( 6,  427, 1, 1, 3, 0.9, CURRENT_DATE - 2 + TIME '05:00', 'Beckenfraktur mit Blutverlust', CURRENT_DATE - 3 + TIME '09:00'),
  -- F4: P-0433 Frischplasma B+, unterlegen
  ( 7,  433, 1, 3, 3, 0.6, CURRENT_DATE + 1 + TIME '08:30', 'Gerinnungsstörung mit INR 2,1 vor Leberteilresektion, leichte Zahnfleischblutung', CURRENT_DATE - 2 + TIME '08:30'),
  -- F4: P-1175 Frischplasma B+, zugeteilt
  ( 8, 1175, 2, 3, 2, 0.8, CURRENT_DATE + 2 + TIME '10:00', 'Verbrauchskoagulopathie bei Sepsis, Fibrinogen 1,1 g/l, großflächige Hämatome', CURRENT_DATE - 2 + TIME '10:00'),
  -- F5: P-0409 Erythrozytenkonzentrat B-, unterlegen
  ( 9,  409, 1, 1, 3, 0.9, CURRENT_DATE + 3 + TIME '15:00', 'Geplante Wirbelsäulen-OP mit erwartetem Blutverlust, Hämoglobin 10,2 g/dl', CURRENT_DATE - 2 + TIME '13:00'),
  -- F6: P-0390 Frischplasma 0+, storniert
  (10,  390, 1, 3, 5, 0.6, CURRENT_DATE + 2 + TIME '14:00', 'Varizenblutung bei Leberzirrhose, Quick 32 %', CURRENT_DATE - 2 + TIME '15:00'),
  -- F6: P-1143 Frischplasma 0+, zugeteilt
  (11, 1143, 2, 3, 2, 0.6, CURRENT_DATE + 2 + TIME '08:00', 'Geplante Herzklappen-OP, Quick 45 %', CURRENT_DATE - 2 + TIME '16:00'),
  -- F7: P-0412 Erythrozytenkonzentrat 0-, beim_chefarzt
  (12,  412, 1, 1, 4, 0.6, CURRENT_DATE + 3 + TIME '09:30', 'Hämoglobin-Abfall auf 7,2 g/dl, Tachykardie 115/min', CURRENT_DATE - 2 + TIME '18:30'),
  -- F7: P-1188 Erythrozytenkonzentrat 0-, beim_chefarzt
  (13, 1188, 2, 1, 4, 0.8, CURRENT_DATE + 3 + TIME '11:00', 'Blutung postoperativ, Hypotonie 95/60 mmHg', CURRENT_DATE - 2 + TIME '19:00'),
  -- F8: P-1170 Thrombozytenkonzentrat A+, unterlegen
  (14, 1170, 2, 2, 3, 0.3, CURRENT_DATE + 2 + TIME '12:00', 'Thrombozyten 12.000/µl nach Chemotherapie, Nasenbluten', CURRENT_DATE - 1 + TIME '07:00'),
  -- F8: P-0418 Thrombozytenkonzentrat A+, unterlegen
  (15,  418, 1, 2, 3, 0.3, CURRENT_DATE + 2 + TIME '08:00', 'Thrombozyten 25.000/µl vor Port-Implantation, Hämatomneigung', CURRENT_DATE - 1 + TIME '08:00'),
  -- F5: P-0400 Erythrozytenkonzentrat B-, zugeteilt
  (16,  400, 1, 1, 2, 0.6, CURRENT_DATE + 2 + TIME '08:00', 'Hüft-TEP-Wechsel mit hohem erwartetem Blutverlust, Hämoglobin 9,1 g/dl, Belastungsdyspnoe', CURRENT_DATE - 1 + TIME '09:00'),
  -- F9: P-0398 Erythrozytenkonzentrat A-, zugeteilt
  (17,  398, 1, 1, 2, 1.0, CURRENT_DATE + 1 + TIME '10:00', 'Hämorrhagischer Schock nach Sturz', CURRENT_DATE - 1 + TIME '10:00'),
  -- F9: P-1150 Erythrozytenkonzentrat A-, unterlegen
  (18, 1150, 2, 1, 3, 1.2, CURRENT_DATE + 1 + TIME '11:30', 'Blässe, Müdigkeit, Schwindel, Kopfschmerzen, Belastungsdyspnoe, Kältegefühl', CURRENT_DATE - 1 + TIME '11:30'),
  -- F10: P-1185 Erythrozytenkonzentrat A+, zugeteilt
  (19, 1185, 2, 1, 2, 1.0, CURRENT_DATE + 2 + TIME '09:00', 'Hüftoperation geplant, Hämoglobin 9,8 g/dl, leichte Müdigkeit', CURRENT_DATE - 1 + TIME '12:00'),
  -- F8: P-0418 Thrombozytenkonzentrat A+, zugeteilt
  (20,  418, 1, 2, 2, 0.3, CURRENT_DATE + 2 + TIME '08:00', 'Thrombozyten 8.000/µl, aktive Schleimhautblutung, Petechien am ganzen Körper', CURRENT_DATE - 1 + TIME '14:00'),
  -- F11: P-1190 Thrombozytenkonzentrat 0-, kein_bestand
  (21, 1190, 2, 2, 6, 0.3, CURRENT_DATE + 1 + TIME '12:30', 'Thrombozyten 18.000/µl vor Knochenmarkpunktion', CURRENT_DATE - 1 + TIME '16:30'),
  -- F12: P-0421 Frischplasma AB-, beim_chefarzt
  (22,  421, 1, 3, 4, 0.5, CURRENT_DATE + 4 + TIME '13:00', 'Akute Blutung, Hypotonie', CURRENT_DATE - 1 + TIME '20:15'),
  -- F12: P-1201 Frischplasma AB-, beim_chefarzt
  (23, 1201, 2, 3, 4, 0.6, CURRENT_DATE + 4 + TIME '07:45', 'Akute Blutung unter Antikoagulation, Hypotonie', CURRENT_DATE - 1 + TIME '20:40');

-- ---------- U_URGENCYSTATUS -----------
-- u_id = sr_id. Kommentar: KI-Einzelbewertungen [1-10] und Stunden bis zur OP beim Anlegen.
-- F12: KI-Ausfall, daher keine Punkte (NULL).
INSERT INTO u_urgencyStatus (u_id, u_sr_id, u_score) VALUES
  ( 1,  1,  76.12),  -- F1  P-1162  KI [9,0; 7,5], h = 49
  ( 2,  2,  53.83),  -- F1  P-0401  KI [6,0; 3,0], h = 50
  ( 3,  3,  67.34),  -- F2  P-0395  KI [8,0], h = 48
  ( 4,  4,  65.70),  -- F2  P-1155  KI [7,5; 5,0], h = 48
  ( 5,  5,  71.79),  -- F3  P-1196  KI [8,0], h = 30
  ( 6,  6,  68.27),  -- F3  P-0427  KI [7,0], h = 20
  ( 7,  7,  59.67),  -- F4  P-0433  KI [7,5; 3,0], h = 72
  ( 8,  8,  56.89),  -- F4  P-1175  KI [7,0; 6,0; 5,0], h = 96
  ( 9,  9,  34.59),  -- F5  P-0409  KI [4,5; 3,0], h = 122
  (10, 10,  65.51),  -- F6  P-0390  KI [8,5; 7,0], h = 95
  (11, 11,  44.40),  -- F6  P-1143  KI [5,5; 3,0], h = 88
  (12, 12,  60.67),  -- F7  P-0412  KI [8,0; 7,0], h = 111
  (13, 13,  60.25),  -- F7  P-1188  KI [8,0; 6,0], h = 112
  (14, 14,  63.84),  -- F8  P-1170  KI [8,0; 5,0], h = 77
  (15, 15,  51.17),  -- F8  P-0418  KI [6,0; 4,0], h = 72
  (16, 16,  54.92),  -- F5  P-0400  KI [6,5; 5,0; 3,0], h = 71
  (17, 17,  73.88),  -- F9  P-0398  KI [9,0], h = 48
  (18, 18,  50.98),  -- F9  P-1150  KI [5,0; 5,0; 5,0; 5,0; 5,0; 5,0], h = 48
  (19, 19,  45.09),  -- F10 P-1185  KI [5,0; 4,0; 2,0], h = 69
  (20, 20,  77.64),  -- F8  P-0418  KI [9,5; 8,0; 4,0], h = 66
  (21, 21,  55.14),  -- F11 P-1190  KI [6,0], h = 44
  (22, 22,   NULL),  -- F12 P-0421  KI-Ausfall
  (23, 23,   NULL);  -- F12 P-1201  KI-Ausfall

-- ---------- SC_SCORECONFLICTS -----------
-- Seite A = Anfrage von Krankenhaus A, Seite B = Anfrage von Krankenhaus B.
INSERT INTO sc_scoreConflicts (sc_id, sc_u_scoreA, sc_u_scoreB, sc_c_id, sc_scoreDiff) VALUES
  ( 1,  2,  1, 1, 22.29),  -- F1  B behält das Blut
  ( 2,  3,  4, 1,  1.64),  -- F2  -> Chefarzt
  ( 3,  6,  5, 1,  3.52),  -- F3  Notfall, B gewinnt
  ( 4,  7,  8, 1,  2.78),  -- F4  -> Chefarzt
  ( 5, 10, 11, 1, 21.11),  -- F6  A behält das Blut
  ( 6, 12, 13, 1,  0.42),  -- F7  -> Chefarzt (offen)
  ( 7, 15, 14, 1, 12.67),  -- F8  B behält das Blut
  ( 8, 17, 18, 1, 22.90),  -- F9  A gewinnt
  ( 9, 20, 14, 1, 13.80),  -- F8  nach dem Veto gewinnt A
  (10, 22, 23, 2,  NULL);  -- F12 KI-Ausfall -> Chefarzt (offen)

-- ---------- E_ESCALATIONS -----------
-- e_ed_id = NULL: Auftrag ist noch offen. Reihenfolge des Eingangs (FIFO) = e_id.
INSERT INTO e_escalations (e_id, e_sc_id, e_cd_id, e_ed_id, e_quantityAllocatedA, e_quantityAllocatedB) VALUES
  (1,  2, 1,    3,  0.6,  0.4),  -- F2  aufgeteilt: A 0,6 L / B 0,4 L
  (2,  4, 1,    2,  0.0,  0.8),  -- F4  Chefarzt gibt B das Blut
  (3,  6, 1, NULL, NULL, NULL),  -- F7  offen
  (4, 10, 1, NULL, NULL, NULL);  -- F12 offen

-- ---------- A_ALLOCATIONCOMMANDS -----------
-- Wer das Blut hält: Zeilen mit Status zugeteilt/geliefert. a_e_id nur bei Chefarzt-Entscheidung.
INSERT INTO a_allocationCommands (a_id, a_u_id, a_d_id, a_e_id, a_st_id, a_quantityRequested, a_quantityAllocated) VALUES
  ( 1,  1, 1, NULL, 2, 0.3, 0.3),  -- F1  P-1162 behält das Blut, OP vorbei
  ( 2,  3, 1,    1, 2, 0.8, 0.6),  -- F2  P-0395 Teilmenge nach Chefarzt-Entscheidung
  ( 3,  4, 1,    1, 2, 0.6, 0.4),  -- F2  P-1155 Teilmenge nach Chefarzt-Entscheidung
  ( 4,  5, 1, NULL, 2, 1.0, 1.0),  -- F3  P-1196 Notfall-Regel, OP vorbei
  ( 5,  8, 1,    2, 1, 0.8, 0.8),  -- F4  P-1175 nach Chefarzt-Entscheidung
  ( 6,  9, 1, NULL, 4, 0.9, 0.9),  -- F5  P-0409 verliert an P-0400 (früherer OP-Termin)
  ( 7, 10, 1, NULL, 3, 0.6, 0.6),  -- F6  P-0390 vom Krankenhaus storniert
  ( 8, 14, 1, NULL, 4, 0.3, 0.3),  -- F8  P-1170 verliert nach dem Veto
  ( 9, 16, 1, NULL, 1, 0.6, 0.6),  -- F5  P-0400 interne Konkurrenz
  (10, 17, 1, NULL, 1, 1.0, 1.0),  -- F9  P-0398 Differenz > 5
  (11, 11, 1, NULL, 1, 0.6, 0.6),  -- F6  P-1143 rückt nach dem Storno nach
  (12, 19, 1, NULL, 1, 1.0, 1.0),  -- F10 P-1185 direkte Zuteilung
  (13, 20, 1, NULL, 1, 0.3, 0.3);  -- F8  P-0418 nach dem Veto

-- ---------- EX_EXPLANATION -----------
-- KI-Begründung: zu jeder automatischen Zuteilung (e_a_id) bzw. zu jedem Chefarzt-Auftrag (e_e_id).
-- Zum KI-Ausfall in F12 gibt es bewusst keine Begründung.
INSERT INTO ex_explanation (e_id, e_e_id, e_a_id, e_text) VALUES
  ( 1, NULL,    1,
   'Krankenhaus A (P-0401): Leitsymptom „Thrombozyten 35.000/µl vor geplanter Knie-OP“ mit 6,0 von 10 Punkten, weil vor der OP ein erhöhtes Blutungsrisiko besteht; Begleitsymptome unter 4 Punkten zählen nicht. Schwere 0,56, OP in 50 Stunden (OP-Nähe 0,49), Dringlichkeits-Score 53,83. Krankenhaus B (P-1162): Leitsymptom „Akute Schleimhautblutung unter Chemotherapie“ mit 9,0 von 10 Punkten, weil eine aktive Blutung bei so wenigen Thrombozyten lebensbedrohlich werden kann; Begleitsymptome ergeben einen Bonus von 0,38. Schwere 0,88, OP in 49 Stunden (OP-Nähe 0,49), Dringlichkeits-Score 76,12. Differenz 22,29 Punkte (mehr als 5): Krankenhaus B behält die Zuteilung.'),
  ( 2, NULL,    4,
   'Krankenhaus A (P-0427): Leitsymptom „Beckenfraktur mit Blutverlust“ mit 7,0 von 10 Punkten, weil Beckenfrakturen stark bluten können. Schwere 0,65, OP in 20 Stunden (OP-Nähe 0,75), Dringlichkeits-Score 68,27. Krankenhaus B (P-1196): Leitsymptom „Akute Magenblutung“ mit 8,0 von 10 Punkten, weil eine akute Blutung schnell zu Kreislaufproblemen führt. Schwere 0,75, OP in 30 Stunden (OP-Nähe 0,65), Dringlichkeits-Score 71,79. Differenz 3,52 Punkte (höchstens 5), aber eine OP liegt in höchstens 24 Stunden (Notfall): Der höhere Score entscheidet, Krankenhaus B erhält das Blut.'),
  ( 3, NULL,    6,
   'Krankenhaus A (P-0409): Leitsymptom „Geplante Wirbelsäulen-OP mit erwartetem Blutverlust“ mit 4,5 von 10 Punkten, weil bei der OP Blutverlust zu erwarten ist, der Zustand aber stabil ist; Begleitsymptome unter 4 Punkten zählen nicht. Schwere 0,42, OP in 122 Stunden (OP-Nähe 0,17), Dringlichkeits-Score 34,59. Der Bestand reicht und keine andere Anfrage konkurriert: direkte Zuteilung.'),
  ( 4, NULL,    7,
   'Krankenhaus A (P-0390): Leitsymptom „Varizenblutung bei Leberzirrhose“ mit 8,5 von 10 Punkten, weil die Blutung bei gestörter Gerinnung schwer zu stoppen ist; Begleitsymptome ergeben einen Bonus von 0,35. Schwere 0,83, OP in 95 Stunden (OP-Nähe 0,25), Dringlichkeits-Score 65,51. Krankenhaus B (P-1143): Leitsymptom „Quick 45 %“ mit 5,5 von 10 Punkten, weil die Gerinnung vor der OP ausgeglichen werden muss, aber keine akute Blutung besteht; Begleitsymptome unter 4 Punkten zählen nicht. Schwere 0,51, OP in 88 Stunden (OP-Nähe 0,28), Dringlichkeits-Score 44,40. Differenz 21,11 Punkte (mehr als 5): Krankenhaus A behält die Zuteilung.'),
  ( 5, NULL,    8,
   'Krankenhaus A (P-0418): Leitsymptom „Thrombozyten 25.000/µl vor Port-Implantation“ mit 6,0 von 10 Punkten, weil für den Eingriff ein höherer Wert nötig ist; Begleitsymptome ergeben einen Bonus von 0,20. Schwere 0,58, OP in 72 Stunden (OP-Nähe 0,35), Dringlichkeits-Score 51,17. Krankenhaus B (P-1170): Leitsymptom „Thrombozyten 12.000/µl nach Chemotherapie“ mit 8,0 von 10 Punkten, weil spontane Blutungen drohen; Begleitsymptome ergeben einen Bonus von 0,25. Schwere 0,77, OP in 77 Stunden (OP-Nähe 0,33), Dringlichkeits-Score 63,84. Differenz 12,67 Punkte (mehr als 5): Krankenhaus B behält die Zuteilung.'),
  ( 6, NULL,    9,
   'Krankenhaus A (P-0400): Leitsymptom „Hüft-TEP-Wechsel mit hohem erwartetem Blutverlust“ mit 6,5 von 10 Punkten, weil bei der Wechsel-OP viel Blut verloren geht; Begleitsymptome ergeben einen Bonus von 0,25. Schwere 0,63, OP in 71 Stunden (OP-Nähe 0,36), Dringlichkeits-Score 54,92. Konkurrenz innerhalb von Krankenhaus A mit P-0409 um Erythrozytenkonzentrat B neg: Der Bestand reicht nur für eine Anfrage. Ohne Score-Vergleich erhält die Anfrage mit dem früheren OP-Termin das Blut, ein Veto ist nicht möglich.'),
  ( 7, NULL,   10,
   'Krankenhaus A (P-0398): Leitsymptom „Hämorrhagischer Schock nach Sturz“ mit 9,0 von 10 Punkten, weil ein Schock sofort lebensbedrohlich ist. Schwere 0,84, OP in 48 Stunden (OP-Nähe 0,50), Dringlichkeits-Score 73,88. Krankenhaus B (P-1150): Leitsymptom „Blässe“ mit 5,0 von 10 Punkten, weil die Beschwerden auf eine Anämie hinweisen, aber keine akute Gefahr besteht; Begleitsymptome ergeben einen Bonus von 0,50. Schwere 0,51, OP in 48 Stunden (OP-Nähe 0,50), Dringlichkeits-Score 50,98. Differenz 22,90 Punkte (mehr als 5): Krankenhaus A erhält das Blut automatisch. Die vielen leichten Symptome von Krankenhaus B erhöhen den Score nur über den begrenzten Bonus.'),
  ( 8, NULL,   11,
   'Krankenhaus B (P-1143): Leitsymptom „Quick 45 %“ mit 5,5 von 10 Punkten, weil die Gerinnung vor der OP ausgeglichen werden muss, aber keine akute Blutung besteht; Begleitsymptome unter 4 Punkten zählen nicht. Schwere 0,51, OP in 88 Stunden (OP-Nähe 0,28), Dringlichkeits-Score 44,40. Nach dem Storno der Bestellung P-0390 (Krankenhaus A) rückt diese Anfrage als nächster wartender Fall nach.'),
  ( 9, NULL,   12,
   'Krankenhaus B (P-1185): Leitsymptom „Hämoglobin 9,8 g/dl“ mit 5,0 von 10 Punkten, weil der Wert für die geplante Hüftoperation knapp ist; Begleitsymptome ergeben einen Bonus von 0,20. Schwere 0,49, OP in 69 Stunden (OP-Nähe 0,37), Dringlichkeits-Score 45,09. Der Bestand reicht und keine andere Anfrage konkurriert: direkte Zuteilung.'),
  (10, NULL,   13,
   'Veto von Krankenhaus A mit aktualisierten Symptomen, neue Bewertung: Krankenhaus A (P-0418): Leitsymptom „aktive Schleimhautblutung“ mit 9,5 von 10 Punkten, weil die Blutung bei so wenigen Thrombozyten lebensbedrohlich werden kann; Begleitsymptome ergeben einen Bonus von 0,60. Schwere 0,94, OP in 66 Stunden (OP-Nähe 0,39), Dringlichkeits-Score 77,64. Krankenhaus B (P-1170): Leitsymptom „Thrombozyten 12.000/µl nach Chemotherapie“ mit 8,0 von 10 Punkten, weil spontane Blutungen drohen; Begleitsymptome ergeben einen Bonus von 0,25. Schwere 0,77, OP in 77 Stunden (OP-Nähe 0,33), Dringlichkeits-Score 63,84. Differenz 13,80 Punkte (mehr als 5): Krankenhaus A erhält das Blut, die Zuteilung an Krankenhaus B wird entzogen.'),
  (11,    1, NULL,
   'Krankenhaus A (P-0395): Leitsymptom „Hämoglobin 6,9 g/dl nach Ulkusblutung“ mit 8,0 von 10 Punkten, weil der niedrige Hb-Wert einen akuten Transfusionsbedarf zeigt. Schwere 0,75, OP in 48 Stunden (OP-Nähe 0,50), Dringlichkeits-Score 67,34. Krankenhaus B (P-1155): Leitsymptom „Postoperative Nachblutung“ mit 7,5 von 10 Punkten, weil die Blutung noch nicht sicher gestillt ist; Begleitsymptome ergeben einen Bonus von 0,25. Schwere 0,72, OP in 48 Stunden (OP-Nähe 0,50), Dringlichkeits-Score 65,70. Differenz 1,64 Punkte (höchstens 5), kein Notfall: zu knapp für eine automatische Entscheidung, der Chefarzt entscheidet.'),
  (12,    2, NULL,
   'Krankenhaus A (P-0433): Leitsymptom „Gerinnungsstörung mit INR 2,1 vor Leberteilresektion“ mit 7,5 von 10 Punkten, weil bei der Resektion ein hohes Blutungsrisiko besteht; Begleitsymptome unter 4 Punkten zählen nicht. Schwere 0,70, OP in 72 Stunden (OP-Nähe 0,35), Dringlichkeits-Score 59,67. Krankenhaus B (P-1175): Leitsymptom „Verbrauchskoagulopathie bei Sepsis“ mit 7,0 von 10 Punkten, weil die Gerinnung durch die Sepsis entgleist; Begleitsymptome ergeben einen Bonus von 0,55. Schwere 0,71, OP in 96 Stunden (OP-Nähe 0,25), Dringlichkeits-Score 56,89. Differenz 2,78 Punkte (höchstens 5), kein Notfall: zu knapp für eine automatische Entscheidung, der Chefarzt entscheidet.'),
  (13,    3, NULL,
   'Krankenhaus A (P-0412): Leitsymptom „Hämoglobin-Abfall auf 7,2 g/dl“ mit 8,0 von 10 Punkten, da es auf einen akuten Bedarf hinweist; Begleitsymptome ergeben einen Bonus von 0,35. Schwere 0,78, OP in 111 Stunden (OP-Nähe 0,20), Dringlichkeits-Score 60,67. Krankenhaus B (P-1188): Leitsymptom „Blutung postoperativ“ mit 8,0 von 10 Punkten, da es auf einen akuten Bedarf hinweist; Begleitsymptome ergeben einen Bonus von 0,30. Schwere 0,78, OP in 112 Stunden (OP-Nähe 0,20), Dringlichkeits-Score 60,25. Differenz 0,42 Punkte (höchstens 5), kein Notfall: zu knapp für eine automatische Entscheidung, der Chefarzt entscheidet.');

-- ---------- V_VETOES -----------
-- F8: Krankenhaus A ficht die Zuteilung an Krankenhaus B an (a_id 8); die Neubewertung ist Anfrage 20.
INSERT INTO v_vetoes (v_id, v_a_id, v_h_id, v_reason, v_createdAt, v_resultingSr_id) VALUES
  (1, 8, 1, 'Zustand hat sich verschlechtert: Thrombozyten jetzt 8.000/µl, aktive Schleimhautblutung', CURRENT_DATE - 1 + TIME '14:00', 20);


-- #################################################################
-- # 6) SEQUENZEN NACHZIEHEN
-- #################################################################
-- Die IDs oben sind fest vergeben, die serial-Sequenzen zählen dabei nicht mit.
-- Ohne diesen Block würde das erste INSERT ohne ID (z. B. aus dem Backend) mit
-- "doppelter Schlüssel" fehlschlagen.
DO $$
BEGIN
  PERFORM setval(pg_get_serial_sequence('bt_bloodType', 'bt_id'), (SELECT max(bt_id) FROM bt_bloodType));
  PERFORM setval(pg_get_serial_sequence('bp_bloodProducts', 'bp_id'), (SELECT max(bp_id) FROM bp_bloodProducts));
  PERFORM setval(pg_get_serial_sequence('rs_requestStatus', 'rs_id'), (SELECT max(rs_id) FROM rs_requestStatus));
  PERFORM setval(pg_get_serial_sequence('as_allocationStatuses', 'as_id'), (SELECT max(as_id) FROM as_allocationStatuses));
  PERFORM setval(pg_get_serial_sequence('c_conflict', 'c_id'), (SELECT max(c_id) FROM c_conflict));
  PERFORM setval(pg_get_serial_sequence('ed_escalationDecision', 'ed_id'), (SELECT max(ed_id) FROM ed_escalationDecision));
  PERFORM setval(pg_get_serial_sequence('h_hospital', 'h_id'), (SELECT max(h_id) FROM h_hospital));
  PERFORM setval(pg_get_serial_sequence('df_donationFacility', 'df_id'), (SELECT max(df_id) FROM df_donationFacility));
  PERFORM setval(pg_get_serial_sequence('ha_hospitolAccount', 'ha_id'), (SELECT max(ha_id) FROM ha_hospitolAccount));
  PERFORM setval(pg_get_serial_sequence('dfa_donationFacilityAccount', 'dfa_id'), (SELECT max(dfa_id) FROM dfa_donationFacilityAccount));
  PERFORM setval(pg_get_serial_sequence('cd_chief_doctor', 'cd_id'), (SELECT max(cd_id) FROM cd_chief_doctor));
  PERFORM setval(pg_get_serial_sequence('p_patients', 'p_id'), (SELECT max(p_id) FROM p_patients));
  PERFORM setval(pg_get_serial_sequence('bi_bloodInventory', 'bi_id'), (SELECT max(bi_id) FROM bi_bloodInventory));
  PERFORM setval(pg_get_serial_sequence('sr_serviceRequests', 'sr_id'), (SELECT max(sr_id) FROM sr_serviceRequests));
  PERFORM setval(pg_get_serial_sequence('u_urgencyStatus', 'u_id'), (SELECT max(u_id) FROM u_urgencyStatus));
  PERFORM setval(pg_get_serial_sequence('sc_scoreConflicts', 'sc_id'), (SELECT max(sc_id) FROM sc_scoreConflicts));
  PERFORM setval(pg_get_serial_sequence('e_escalations', 'e_id'), (SELECT max(e_id) FROM e_escalations));
  PERFORM setval(pg_get_serial_sequence('a_allocationCommands', 'a_id'), (SELECT max(a_id) FROM a_allocationCommands));
  PERFORM setval(pg_get_serial_sequence('ex_explanation', 'e_id'), (SELECT max(e_id) FROM ex_explanation));
  PERFORM setval(pg_get_serial_sequence('v_vetoes', 'v_id'), (SELECT max(v_id) FROM v_vetoes));
END $$;
