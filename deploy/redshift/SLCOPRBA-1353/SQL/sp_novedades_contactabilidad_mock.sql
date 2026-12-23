-- Novedades - dominio CONTACTABILIDAD (ESPEJO MOCK)
-- Espejo del real. Generado por
-- SUSTITUCION DE FUENTES: no se edita a mano. Regenerar con
-- tools/gen_novedades_espejo_contact.py.
-- Solo cambian los nombres de los objetos: _edf -> _mock en el
-- procedimiento y en la tabla final, sufijo _mock en la etapa 9 de
-- Ubicacion y v_xpm_* -> v_mock_* en las dos vistas de insumo. El diff
-- contra el real debe salir vacio modulo esos nombres.
-- La justificacion de D-NOV-08 vive en el archivo real.

CREATE OR REPLACE PROCEDURE bdm_datos.sp_novedades_contactabilidad_mock(
    p_lote INTEGER
)
NONATOMIC
LANGUAGE plpgsql
AS $$
BEGIN

  -- ------------------------------------------------------------
  -- FECHA ESTABLE (SLCOPRBA-1450, 2026-12-23). La tabla se recarga entera en
  -- cada corrida y antes TODAS sus filas quedaban con GETDATE(): el
  -- exportador DELTA (fecha_actualizacion > frontera) las veia como cambiadas
  -- y mandaba la tabla completa -- en PDN cientos de millones de filas -- a
  -- DynamoDB y al Bureau. Ahora la fila que sale IDENTICA a la de la corrida
  -- anterior conserva su fecha; la que cambio o es nueva lleva la de hoy.
  --   1) foto: llave + huella (MD5 de las columnas del contrato, SIN lote,
  --      fecha_actualizacion ni usuario_bd) + fecha, de la tabla actual;
  --   2) nueva: el calculo de siempre, en una tabla con el MISMO DDL
  --      (LIKE), para que la huella se calcule sobre los mismos tipos en los
  --      dos lados -- un DATE contra un TIMESTAMP daria huellas distintas;
  --   3) TRUNCATE + INSERT desde nueva, con la fecha de la foto si la huella
  --      coincide.
  -- La foto agrupa por (llave, huella): si la tabla vieja trajera la llave
  -- repetida, el LEFT JOIN no multiplica.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_contact_foto_mock;
  CREATE TABLE bdm_tempo.stg_nov_contact_foto_mock
  DISTSTYLE KEY DISTKEY (ubicacion_id)
  AS
  SELECT x.ubicacion_id, x.huella, MIN(x.fecha_actualizacion) AS fecha_actualizacion
  FROM ( SELECT v.ubicacion_id,
                MD5(COALESCE(CAST(v.id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.contactabilidad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.fecha_ultimo_contacto AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.fecha_gestion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.mejor_dia_gestion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.mejor_hora_gestion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.reportado_por AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.sector AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.ubicacion_id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.peso AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.mejor_resultado_3meses AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.mejor_resultado_6meses AS VARCHAR(1000)), '~')) AS huella,
                v.fecha_actualizacion
           FROM bdm_datos.mat_info_contactabilidad_mock v ) x
  GROUP BY x.ubicacion_id, x.huella;

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_contact_nueva_mock;
  CREATE TABLE bdm_tempo.stg_nov_contact_nueva_mock (LIKE bdm_datos.mat_info_contactabilidad_mock);

  INSERT INTO bdm_tempo.stg_nov_contact_nueva_mock (
    id, contactabilidad, fecha_ultimo_contacto, fecha_gestion,
    mejor_dia_gestion, mejor_hora_gestion, reportado_por, sector,
    ubicacion_id, peso, mejor_resultado_3meses, mejor_resultado_6meses,
    lote, fecha_actualizacion, usuario_bd
  )
  SELECT CAST(NULL AS BIGINT)         AS id,
         CAST(NULL AS VARCHAR(2))     AS contactabilidad,
         u.fecha_ultimo_contacto,
         CAST(NULL AS TIMESTAMP)      AS fecha_gestion,
         CAST(NULL AS VARCHAR(10))    AS mejor_dia_gestion,
         CAST(NULL AS VARCHAR(20))    AS mejor_hora_gestion,
         u.reportado_por,
         CAST(NULL AS VARCHAR(100))   AS sector,
         u.ubicacion_id,
         CAST(NULL AS BIGINT)         AS peso,
         CAST(NULL AS VARCHAR(100))   AS mejor_resultado_3meses,
         CAST(NULL AS VARCHAR(100))   AS mejor_resultado_6meses,
         p_lote, GETDATE(), CURRENT_USER
  FROM (
    -- El ranking va en una subconsulta del FROM y NO en la lista del SELECT:
    -- una subconsulta escalar en la proyeccion la rechaza Redshift en
    -- EJECUCION con XX000, y el banco sobre PostgreSQL no la caza (es el
    -- tercer punto ciego, el que tumbo el job #407 en NOV-UB-14).
    SELECT e9.id                                      AS ubicacion_id,
           MAX(rpu.fecha_relacion_persona_ubicaci)    AS fecha_ultimo_contacto,
           -- El suscriptor del reporte MAS RECIENTE. Quien lo elige es la
           -- ventana de la derivada `ult`, que ya deja una fila por
           -- ubicacion; este MAX() solo existe para satisfacer el GROUP BY.
           MAX(ult.id_buro_suscriptor)                AS reportado_por
    FROM   bdm_tempo.stg_nov_ubica_etapa_9_mock e9
    LEFT JOIN bdm_tempo.v_mock_relacion_persona_ubicacion rpu
           ON rpu.cod_dw_persona_ubic = e9.id
    LEFT JOIN (
      SELECT cod_dw_persona_ubic,
             id_buro_suscriptor
      FROM (
        SELECT r.cod_dw_persona_ubic,
               r.id_buro_suscriptor,
               ROW_NUMBER() OVER (
                 PARTITION BY r.cod_dw_persona_ubic
                 ORDER BY r.fecha_reporte DESC NULLS LAST,
                          r.id_buro_suscriptor DESC NULLS LAST
               ) AS rn
        FROM bdm_tempo.v_mock_reporte_relacion_persona_ubica r
      ) q
      WHERE q.rn = 1
    ) ult
           ON ult.cod_dw_persona_ubic = e9.id
    GROUP BY e9.id
  ) u;

  TRUNCATE TABLE bdm_datos.mat_info_contactabilidad_mock;

  INSERT INTO bdm_datos.mat_info_contactabilidad_mock (
    id, contactabilidad, fecha_ultimo_contacto, fecha_gestion, mejor_dia_gestion, mejor_hora_gestion, reportado_por, sector, ubicacion_id, peso, mejor_resultado_3meses, mejor_resultado_6meses, lote, fecha_actualizacion, usuario_bd
  )
  SELECT n.id,
         n.contactabilidad,
         n.fecha_ultimo_contacto,
         n.fecha_gestion,
         n.mejor_dia_gestion,
         n.mejor_hora_gestion,
         n.reportado_por,
         n.sector,
         n.ubicacion_id,
         n.peso,
         n.mejor_resultado_3meses,
         n.mejor_resultado_6meses,
         n.lote,
         CASE WHEN f.ubicacion_id IS NOT NULL THEN f.fecha_actualizacion
              ELSE n.fecha_actualizacion END,
         n.usuario_bd
  FROM bdm_tempo.stg_nov_contact_nueva_mock n
  LEFT JOIN bdm_tempo.stg_nov_contact_foto_mock f
         ON f.ubicacion_id  = n.ubicacion_id
        AND f.huella = MD5(COALESCE(CAST(n.id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.contactabilidad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.fecha_ultimo_contacto AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.fecha_gestion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.mejor_dia_gestion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.mejor_hora_gestion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.reportado_por AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.sector AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.ubicacion_id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.peso AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.mejor_resultado_3meses AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.mejor_resultado_6meses AS VARCHAR(1000)), '~'));

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_contact_nueva_mock;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_contact_foto_mock;

END;
$$;
