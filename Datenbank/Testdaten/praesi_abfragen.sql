-- =================================================================
-- PrioDrop – Abfragen für die Statuspräsentation
-- Voraussetzung: blutverteilung_ddl.sql und blutverteilung_testdaten.sql sind eingespielt.
-- =================================================================


-- 1) Alle Blutanfragen beider Krankenhäuser mit Blutprodukt, OP-Termin, Score und Status
--    (für den Screenshot)
SELECT sr.sr_id                                                        AS anfrage,
       h.h_name                                                        AS krankenhaus,
       'P-' || lpad(p.p_id::text, 4, '0')                              AS patient,
       bp.bp_description                                               AS blutprodukt,
       bt.bt_name || CASE WHEN bt.bt_rhesusFactor THEN '+' ELSE '-' END AS blutgruppe,
       sr.sr_quantityNeeded                                            AS menge_l,
       to_char(sr.sr_scheduledSurgery, 'DD.MM.YYYY HH24:MI')           AS op_termin,
       u.u_score                                                       AS score,
       rs.rs_label                                                     AS status
FROM sr_serviceRequests sr
JOIN h_hospital         h  ON h.h_id    = sr.sr_h_id
JOIN p_patients         p  ON p.p_id    = sr.sr_p_id
JOIN bt_bloodType       bt ON bt.bt_id  = p.p_bt_id
JOIN bp_bloodProducts   bp ON bp.bp_id  = sr.sr_bp_id
JOIN rs_requestStatus   rs ON rs.rs_id  = sr.sr_st_id
LEFT JOIN u_urgencyStatus u ON u.u_sr_id = sr.sr_id
ORDER BY sr.sr_createdAt;


-- 2) Offene Aufträge beim Chefarzt in Reihenfolge des Eingangs (FIFO)
SELECT e.e_id                                                          AS auftrag,
       c.c_label                                                       AS grund,
       bp.bp_description || ' ' || bt.bt_name
         || CASE WHEN bt.bt_rhesusFactor THEN '+' ELSE '-' END         AS blut,
       'P-' || lpad(pa.p_id::text, 4, '0')                             AS patient_a,
       ua.u_score                                                      AS score_a,
       'P-' || lpad(pb.p_id::text, 4, '0')                             AS patient_b,
       ub.u_score                                                      AS score_b,
       sc.sc_scoreDiff                                                 AS differenz,
       cd.cd_name                                                      AS chefarzt
FROM e_escalations      e
JOIN sc_scoreConflicts  sc  ON sc.sc_id  = e.e_sc_id
JOIN c_conflict         c   ON c.c_id    = sc.sc_c_id
JOIN cd_chief_doctor    cd  ON cd.cd_id  = e.e_cd_id
JOIN u_urgencyStatus    ua  ON ua.u_id   = sc.sc_u_scoreA
JOIN sr_serviceRequests sra ON sra.sr_id = ua.u_sr_id
JOIN p_patients         pa  ON pa.p_id   = sra.sr_p_id
JOIN u_urgencyStatus    ub  ON ub.u_id   = sc.sc_u_scoreB
JOIN sr_serviceRequests srb ON srb.sr_id = ub.u_sr_id
JOIN p_patients         pb  ON pb.p_id   = srb.sr_p_id
JOIN bp_bloodProducts   bp  ON bp.bp_id  = sra.sr_bp_id
JOIN bt_bloodType       bt  ON bt.bt_id  = pa.p_bt_id
WHERE e.e_ed_id IS NULL
ORDER BY e.e_id;
