-- Rollback de sp_preparar_base_contacto_edf (Redshift no soporta IF EXISTS en DROP PROCEDURE)
DROP PROCEDURE bdm_datos.sp_preparar_base_contacto_edf(INTEGER);
DROP TABLE IF EXISTS bdm_tempo.stg_base_contacto;
DROP TABLE IF EXISTS bdm_tempo.stg_ubic_bloqueada;
DROP TABLE IF EXISTS bdm_tempo.stg_reporte_conteo;
DROP TABLE IF EXISTS bdm_tempo.stg_base_contacto_ctl;
