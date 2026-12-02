-- Orquestador ordenamiento EDF (cadena interna; preferir sp_ordenamiento_ciclo)
CREATE OR REPLACE PROCEDURE bdm_datos.sp_ordenamiento_ejecucion_edf(
  p_preparar_insumos BOOLEAN,
  p_modo             VARCHAR,
  p_lote             INTEGER,
  p_watermark        DATE
)
NONATOMIC
LANGUAGE plpgsql
AS $$
DECLARE
  v_modo VARCHAR(64) := COALESCE(NULLIF(TRIM(p_modo), ''), 'FULL');
BEGIN
  -- Fase 1: la foto de la base, una vez por lote. Este orquestador NO abre
  -- corrida y puede invocarse suelto (su encabezado dice "preferir
  -- sp_ordenamiento_ciclo"), asi que necesita su propia llamada. Idempotente
  -- por lote; la nota larga esta en 16_sp_unificacion_ciclo.sql.
  CALL bdm_datos.sp_preparar_base_contacto_edf(p_lote);

  IF COALESCE(p_preparar_insumos, TRUE) THEN
    CALL bdm_datos.sp_ordenamiento_preparar_insumos_edf(v_modo, p_lote, p_watermark);
  END IF;

  -- 2026-10-20: faltaban la Fase 2 y la Fase 3, y el scoring lee los insumos
  -- que deja la 3. Mismo orden que 19_sp_ordenamiento_ciclo.sql: cuentas
  -- antes que ubicaciones, porque el Portafolio es insumo del vector.
  CALL bdm_datos.sp_ordenamiento_cuentas_edf(p_lote);
  CALL bdm_datos.sp_ordenamiento_ubicaciones_edf(p_lote);

  CALL bdm_datos.sp_ordenamiento_scoring_dir_edf();
  CALL bdm_datos.sp_ordenamiento_scoring_tel_edf();
  CALL bdm_datos.sp_ordenamiento_scoring_cel_edf();
  CALL bdm_datos.sp_ordenamiento_scoring_ema_edf();
  CALL bdm_datos.sp_ordenamiento_consolidacion_edf();
  CALL bdm_datos.sp_ordenamiento_drop_staging_edf();
END;
$$;

-- SLCOPRBA-1355: re-DPLY DEV post DROP SCHEMA strct #256
