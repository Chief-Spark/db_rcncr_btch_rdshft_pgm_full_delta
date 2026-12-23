-- Novedades - dominio INFO BASICA (ESPEJO MOCK)
-- Espejo del real. Generado por
-- SUSTITUCION DE FUENTES: no se edita a mano. Regenerar con
-- tools/gen_novedades_espejo_inbas.py.
-- Solo cambian tres nombres: el procedimiento, la tabla final y la
-- vista de insumo. El diff contra el real debe salir vacio modulo
-- esos nombres. Las justificaciones viven en el archivo real.

CREATE OR REPLACE PROCEDURE bdm_datos.sp_novedades_info_basica_mock(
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
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_inbas_foto_mock;
  CREATE TABLE bdm_tempo.stg_nov_inbas_foto_mock
  DISTSTYLE KEY DISTKEY (id)
  AS
  SELECT x.id, x.huella, MIN(x.fecha_actualizacion) AS fecha_actualizacion
  FROM ( SELECT v.id,
                MD5(COALESCE(CAST(v.id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.primer_nombre AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.segundo_nombre AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.primer_apellido AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.segundo_apellido AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.nombre_completo AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.cod_tipo_ident_fte AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.tipo_identificacion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.numero_identificacion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.estado_documento AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.rango_edad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.lugar_expedicion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.fecha_expedicion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.genero AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.ciiu AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.actividad_economica AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.razon_social AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.pagina_web AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.mosaic_id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.departamento_expedicion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.cod_pin_persona AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(v.rut AS VARCHAR(1000)), '~')) AS huella,
                v.fecha_actualizacion
           FROM bdm_datos.mat_info_basica_mock v ) x
  GROUP BY x.id, x.huella;

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_inbas_nueva_mock;
  CREATE TABLE bdm_tempo.stg_nov_inbas_nueva_mock (LIKE bdm_datos.mat_info_basica_mock);

  INSERT INTO bdm_tempo.stg_nov_inbas_nueva_mock (
    id, primer_nombre, segundo_nombre, primer_apellido, segundo_apellido,
    nombre_completo, cod_tipo_ident_fte, tipo_identificacion,
    numero_identificacion, estado_documento, rango_edad, lugar_expedicion,
    fecha_expedicion, genero, ciiu, actividad_economica, razon_social,
    pagina_web, mosaic_id, departamento_expedicion, cod_pin_persona, rut,
    lote, fecha_actualizacion, usuario_bd
  )
  SELECT pb.id_buro_persona,
         pb.primer_nombre,
         pb.segundo_nombre,
         pb.primer_apellido,
         pb.segundo_apellido,
         pb.nombre_completo,
         pb.cod_tipo_ident_fte,
         pb.tipo_identificacion,
         pb.numero_identificacion,
         pb.estado_documento,
         pb.rango_edad,
         pb.lugar_expedicion,
         pb.fecha_expedicion,
         pb.genero,
         pb.ciiu,
         pb.actividad_economica,
         pb.razon_social,
         pb.pagina_web,
         pb.mosaic_id,
         pb.departamento_expedicion,
         pb.cod_pin_persona,
         pb.rut,
         p_lote, GETDATE(), CURRENT_USER
  FROM ( SELECT v.*,
                -- UNA FILA POR PERSONA, Y YA NO SE SUPONE (SLCOPRBA-1450,
                -- PDN 22-dic): el xpm de EDF en PDN trae 165 pins repetidos
                -- ~200 veces cada uno (cero colisiones de hash: es el mismo
                -- pin), y la vista los dejaba pasar. La llave de la tabla es
                -- ID sola, asi que se queda una fila, con desempate fijo
                -- para que dos corridas elijan la misma.
                ROW_NUMBER() OVER (
                  PARTITION BY v.id_buro_persona
                  ORDER BY CASE WHEN v.numero_identificacion IS NULL THEN 1 ELSE 0 END,
                           v.fecha_expedicion DESC NULLS LAST,
                           v.cod_tipo_ident_fte NULLS LAST,
                           v.numero_identificacion NULLS LAST,
                           v.nombre_completo NULLS LAST
                ) AS rn
           FROM bdm_tempo.v_mock_persona_basica v
          -- Sin id no hay llave, y una fila sin llave no la puede leer
          -- nadie: el UPSERT del legado une por ID y una fila con ID nulo no
          -- casa ni con ella misma. Se descarta aqui en vez de dejarla
          -- entrar y ensuciar el conteo.
          WHERE v.id_buro_persona IS NOT NULL ) pb
  WHERE pb.rn = 1;

  TRUNCATE TABLE bdm_datos.mat_info_basica_mock;

  INSERT INTO bdm_datos.mat_info_basica_mock (
    id, primer_nombre, segundo_nombre, primer_apellido, segundo_apellido, nombre_completo, cod_tipo_ident_fte, tipo_identificacion, numero_identificacion, estado_documento, rango_edad, lugar_expedicion, fecha_expedicion, genero, ciiu, actividad_economica, razon_social, pagina_web, mosaic_id, departamento_expedicion, cod_pin_persona, rut, lote, fecha_actualizacion, usuario_bd
  )
  SELECT n.id,
         n.primer_nombre,
         n.segundo_nombre,
         n.primer_apellido,
         n.segundo_apellido,
         n.nombre_completo,
         n.cod_tipo_ident_fte,
         n.tipo_identificacion,
         n.numero_identificacion,
         n.estado_documento,
         n.rango_edad,
         n.lugar_expedicion,
         n.fecha_expedicion,
         n.genero,
         n.ciiu,
         n.actividad_economica,
         n.razon_social,
         n.pagina_web,
         n.mosaic_id,
         n.departamento_expedicion,
         n.cod_pin_persona,
         n.rut,
         n.lote,
         CASE WHEN f.id IS NOT NULL THEN f.fecha_actualizacion
              ELSE n.fecha_actualizacion END,
         n.usuario_bd
  FROM bdm_tempo.stg_nov_inbas_nueva_mock n
  LEFT JOIN bdm_tempo.stg_nov_inbas_foto_mock f
         ON f.id  = n.id
        AND f.huella = MD5(COALESCE(CAST(n.id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.primer_nombre AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.segundo_nombre AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.primer_apellido AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.segundo_apellido AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.nombre_completo AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.cod_tipo_ident_fte AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.tipo_identificacion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.numero_identificacion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.estado_documento AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.rango_edad AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.lugar_expedicion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.fecha_expedicion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.genero AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.ciiu AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.actividad_economica AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.razon_social AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.pagina_web AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.mosaic_id AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.departamento_expedicion AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.cod_pin_persona AS VARCHAR(1000)), '~')
                 || '|' || COALESCE(CAST(n.rut AS VARCHAR(1000)), '~'));

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_inbas_nueva_mock;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_inbas_foto_mock;

END;
$$;
