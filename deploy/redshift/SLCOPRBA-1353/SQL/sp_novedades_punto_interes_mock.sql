-- Novedades - dominio PUNTO DE INTERES (ESPEJO MOCK)
-- Espejo del real. Generado por
-- SUSTITUCION DE FUENTES: no se edita a mano. Regenerar con
-- tools/gen_novedades_espejo_pinter.py.
-- Cuatro nombres cambian: el procedimiento, la tabla final, las
-- distancias GEO y la etapa 9 de Ubicacion. El diff contra el real
-- debe salir vacio modulo esos nombres. Las justificaciones viven en
-- el archivo real.

CREATE OR REPLACE PROCEDURE bdm_datos.sp_novedades_punto_interes_mock(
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
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_foto_mock;
  CREATE TABLE bdm_tempo.stg_nov_pinter_foto_mock
  DISTSTYLE KEY DISTKEY (id)
  AS
  SELECT x.id, x.huella, MIN(x.fecha_actualizacion) AS fecha_actualizacion
  FROM ( SELECT v.id,
                MD5(COALESCE(CAST(v.id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.nombre AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.distancia AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.descripcion_tipo_punto_interes AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.ubicacion_id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.nombre_entidad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.nit_entidad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.latitud AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.longitud AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.tipo AS VARCHAR(1000)), '~')) AS huella,
                v.fecha_actualizacion
           FROM bdm_datos.mat_info_punto_interes_mock v ) x
  GROUP BY x.id, x.huella;

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_nueva_mock;
  CREATE TABLE bdm_tempo.stg_nov_pinter_nueva_mock (LIKE bdm_datos.mat_info_punto_interes_mock);

  INSERT INTO bdm_tempo.stg_nov_pinter_nueva_mock (
    id, nombre, distancia, descripcion_tipo_punto_interes, ubicacion_id,
    nombre_entidad, nit_entidad, latitud, longitud, tipo,
    lote, fecha_actualizacion, usuario_bd
  )
  SELECT FNV_HASH(CAST(d.cod_dw_ubic AS VARCHAR)
                  || '|' || d.tipo_punto_interes
                  || '|' || d.cod_punto_interes_host)   AS id,
         d.nombre_punto_interes                         AS nombre,
         d.distancia_punto_interes                      AS distancia,
         -- La descripcion del catalogo V_TIPO_PUNTO_INTERES, que el legado
         -- pone aqui tal cual (Novedad.sql:4796). ENTREGADO EL 2026-12-12 y
         -- persistido en 28_ddl_catalogo_tipo_pto_int.sql, 75 filas.
         --   EL COALESCE CON EL CRUDO ES DIVERGENCIA DELIBERADA: el legado
         --   no lo lleva. Sin el, un codigo que no case con el catalogo
         --   dejaria la columna en NULL y el fallo seria invisible -- la
         --   trampa que ya se pago con el catalogo de tipo de cuenta. Con
         --   el, el valor crudo sobrevive y se ve en el dato.
         CAST(COALESCE(tpi.descripcion_tipo_punto_interes,
                       d.tipo_punto_interes) AS VARCHAR(1000))
                                                        AS descripcion_tipo_punto_interes,
         d.cod_dw_ubic                                  AS ubicacion_id,
         CAST(NULL AS VARCHAR(1000))                    AS nombre_entidad,
         CAST(NULL AS VARCHAR(20))                      AS nit_entidad,
         -- Las del PUNTO DE INTERES, no las de la ubicacion. VARCHAR porque
         -- asi lo declara el contrato (SCHEMA P0035_13), que es lo que el
         -- 120.TPT castea al exportar.
         CAST(d.latitud_punto_interes AS VARCHAR(40))   AS latitud,
         CAST(d.longitud_punto_interes AS VARCHAR(40))  AS longitud,
         hpi.descripcion                                AS tipo,
         p_lote, GETDATE(), CURRENT_USER
  FROM bdm_datos.geo_distancias_mock d
  -- El universo de Ubicacion, agrupado por cod_dw_ubic. Va en subconsulta
  -- con DISTINCT y no como join directo a la etapa 9: esa tabla tiene una
  -- fila por persona-ubicacion y multiplicaria cada punto de interes.
  INNER JOIN (
    SELECT DISTINCT e9.cod_dw_ubic
    FROM bdm_tempo.stg_nov_ubica_etapa_9_mock e9
    WHERE e9.cod_dw_ubic IS NOT NULL
  ) u
    ON u.cod_dw_ubic = d.cod_dw_ubic
  -- No multiplica: los 34 valor_fuente del catalogo son distintos entre si.
  LEFT JOIN bdm_datos.catalogo_hom_tipo_pto_int hpi
    ON hpi.valor_fuente = d.tipo_punto_interes
  -- Tampoco multiplica: los 75 Cod_Tipo_Punto_Interes_Host son distintos.
  -- Es la MISMA llave que la homologacion, y no por casualidad: el legado
  -- encadena V_TIPO_PUNTO_INTERES -> V_Hom_Tipo_Pto_Int_Linea por el Host
  -- (Novedad.sql:4891), de modo que los 34 valor_fuente son un subconjunto
  -- de estos 75.
  LEFT JOIN bdm_datos.catalogo_tipo_pto_int tpi
    ON tpi.cod_tipo_punto_interes_host = d.tipo_punto_interes;

  TRUNCATE TABLE bdm_datos.mat_info_punto_interes_mock;

  INSERT INTO bdm_datos.mat_info_punto_interes_mock (
    id, nombre, distancia, descripcion_tipo_punto_interes, ubicacion_id, nombre_entidad, nit_entidad, latitud, longitud, tipo, lote, fecha_actualizacion, usuario_bd
  )
  SELECT n.id,
         n.nombre,
         n.distancia,
         n.descripcion_tipo_punto_interes,
         n.ubicacion_id,
         n.nombre_entidad,
         n.nit_entidad,
         n.latitud,
         n.longitud,
         n.tipo,
         n.lote,
         CASE WHEN f.id IS NOT NULL THEN f.fecha_actualizacion
              ELSE n.fecha_actualizacion END,
         n.usuario_bd
  FROM bdm_tempo.stg_nov_pinter_nueva_mock n
  LEFT JOIN bdm_tempo.stg_nov_pinter_foto_mock f
         ON f.id  = n.id
        AND f.huella = MD5(COALESCE(CAST(n.id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.nombre AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.distancia AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.descripcion_tipo_punto_interes AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.ubicacion_id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.nombre_entidad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.nit_entidad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.latitud AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.longitud AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.tipo AS VARCHAR(1000)), '~'));

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_nueva_mock;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_foto_mock;

END;
$$;
