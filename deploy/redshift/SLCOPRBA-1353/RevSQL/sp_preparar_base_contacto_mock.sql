-- Rollback de sp_preparar_base_contacto_mock (Redshift no soporta IF EXISTS en DROP PROCEDURE)
DROP PROCEDURE bdm_datos.sp_preparar_base_contacto_mock(INTEGER);
DROP TABLE IF EXISTS bdm_tempo.stg_mock_base_contacto;
DROP TABLE IF EXISTS bdm_tempo.stg_mock_ubic_bloqueada;
DROP TABLE IF EXISTS bdm_tempo.stg_mock_reporte_conteo;
DROP TABLE IF EXISTS bdm_tempo.stg_mock_base_contacto_ctl;
