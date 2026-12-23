-- ============================================================
-- sp_novedades_punto_interes_edf.sql
-- SLCOPRBA-1399: dominio PUNTO DE INTERES de Novedades (d7), via REAL.
-- (repo pgm / db_rcncr_btch_rdshft_pgm)
-- UTF-8 sin BOM. Sin acentos a proposito.
--
-- LEGADO: PRO_Novedad_Linea_Punto_Interes (Novedad.sql:4585-5031).
--
-- ------------------------------------------------------------
-- LA FUENTE ES NUESTRA PROPIA geo_distancias, Y ESO ES LO QUE DESBLOQUEO EL
-- DOMINIO. El legado cruza cuatro vistas de Teradata --
-- V_RELACION_UBICACION_PUNTO_INT, V_PUNTO_DE_INTERES_GEO,
-- V_TIPO_PUNTO_INTERES y RELACION_PUNTO_INTERES_X_PERS
-- (Novedad.sql:4807-4811) -- que son la version Teradata de la respuesta de
-- ArcGIS al contrato Salida_Distancias. Esa respuesta ya la cargamos
-- nosotros.
--
-- EL NOMBRE DEL PUNTO LLEGABA Y SE TIRABA, y la nota estaba escrita:
-- sp_geo_cargar_distancias.sql decia "col08 Nombre_Punto_Interes (no se
-- guarda: geo_distancias no tiene columna; va con Novedades d7)". Hoy
-- geo_distancias tiene la columna y el cargador la persiste.
--   CORRIGE UNA AFIRMACION DEL TABLERO: decia que d7 estaba bloqueada
--   porque "el contrato de distancias no persiste el nombre". El contrato SI
--   lo trae, en col08; era nuestra tabla la que no tenia donde ponerlo.
--
-- ------------------------------------------------------------
-- OCHO DE LAS DIEZ COLUMNAS SE POBLAN. Las dos que no, y por que:
--   nombre_entidad -> salen de RELACION_PUNTO_INTERES_X_PERS
--   nit_entidad       (NOMBRE_SUSCRIPTOR y NUM_IDENT, Novedad.sql:4801-4802),
--                     una tabla que no existe de este lado y que NO viaja en
--                     el contrato de distancias. Es peticion, no codigo.
-- Van en NULL y no en un valor por defecto: NULL dice "no hay con que
-- medir". La distincion de F1-08 y de NOV-UB-12.
--
-- `tipo` ENTRO EL 2026-10-22 con V_Hom_Tipo_Pto_Int_Linea
-- (27_ddl_catalogo_hom_tipo_pto_int.sql, 34 filas sin un Valor_Fuente
-- repetido). El legado hace TIPO = h2.Descripcion_Hom_Tipo_Pto_Int_Linea
-- uniendo por Cod_Tipo_Punto_Interes_Host (Novedad.sql:4879, :4891).
--   LA LLAVE NO ES LA MISMA Y ESO HAY QUE DECIRLO: ese
--   Cod_Tipo_Punto_Interes_Host es una columna de V_TIPO_PUNTO_INTERES
--   (:4806), el catalogo que NO se ha entregado. Unimos por
--   geo_distancias.tipo_punto_interes, la col07 del contrato
--   Salida_Distancias. Los 34 Valor_Fuente son codigos SIC de cuatro
--   digitos y casan uno a uno con su descripcion, que es la taxonomia con
--   la que ArcGIS clasifica un POI; que col07 traiga ese codigo y no la
--   descripcion es HIPOTESIS, no esta probado, y no hay con que probarlo
--   hasta que llegue un archivo de distancias real. La consulta que lo
--   cierra en una linea esta escrita en la cabecera del catalogo.
--   El riesgo de cablearlo antes es nulo: va por LEFT JOIN, de modo que
--   una llave equivocada deja `tipo` en NULL, que es donde estaba.
--
-- ------------------------------------------------------------
-- EL id SE DERIVA, Y HAY QUE SABERLO ANTES DE COMPARARLO CON TERADATA.
-- El legado usa COD_DW_UBIC_PUNTO_INTERES, la llave de la fila de relacion
-- ubicacion-punto, que no viaja en el contrato. Se deriva con FNV_HASH de
-- las tres columnas que SI viajan y que forman esa misma relacion:
-- (cod_dw_ubic, tipo_punto_interes, cod_punto_interes_host), que es la clave
-- 1:N declarada del contrato. Es el mismo patron que cod_dw_persona_ubic,
-- derivado de (id, index).
--   DIVERGENCIA ANOTADA: el VALOR no coincide con el de Teradata. La
--   IDENTIDAD de la fila si, y es estable entre corridas, que es lo que el
--   UPSERT necesita.
--
-- EL UNIVERSO SE ACOTA POR LA ETAPA 9 DE UBICACION, y es paridad real: el
-- legado parte de (SELECT COD_DW_UBIC, COUNT(1) FROM TMP_UBICA_ETAPA_9
-- GROUP BY 1) e INNER JOIN contra la relacion (Novedad.sql:4807-4808). Un
-- punto de interes de una ubicacion que Ubicacion no valido no se publica.
-- Por eso este SP corre DESPUES de Ubicacion.
--   EL GROUP BY DEL LEGADO ES LO QUE EVITA EL FAN-OUT: la etapa 9 tiene una
--   fila por persona-ubicacion y puede haber varias por cod_dw_ubic. Sin
--   agrupar, cada punto de interes se multiplicaria por ellas. Aqui se
--   reproduce con un SELECT DISTINCT, que da el mismo universo y no arrastra
--   el COUNT que el legado calcula y no usa.
--
-- GRANO: una fila por (ubicacion, punto de interes). La llave de la tabla
-- son las DOS columnas (ID, UBICACION_ID) -- 120.TPT:367-368 --, y
-- geo_distancias ya es unica por su clave 1:N, que el cargador deduplica.
--
-- CONTRATO DE CARGA: FOTO COMPLETA (111.BTQ:820). TRUNCATE + INSERT.
--
-- FIRMA: (INTEGER). No es orquestador: recibe solo el lote.
-- NONATOMIC en toda la cadena de CALL.
-- ============================================================
CREATE OR REPLACE PROCEDURE bdm_datos.sp_novedades_punto_interes_edf(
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
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_foto;
  CREATE TABLE bdm_tempo.stg_nov_pinter_foto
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
           FROM bdm_datos.mat_info_punto_interes v ) x
  GROUP BY x.id, x.huella;

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_nueva;
  CREATE TABLE bdm_tempo.stg_nov_pinter_nueva (LIKE bdm_datos.mat_info_punto_interes);

  INSERT INTO bdm_tempo.stg_nov_pinter_nueva (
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
  FROM bdm_datos.geo_distancias d
  -- El universo de Ubicacion, agrupado por cod_dw_ubic. Va en subconsulta
  -- con DISTINCT y no como join directo a la etapa 9: esa tabla tiene una
  -- fila por persona-ubicacion y multiplicaria cada punto de interes.
  INNER JOIN (
    SELECT DISTINCT e9.cod_dw_ubic
    FROM bdm_tempo.stg_nov_ubica_etapa_9 e9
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

  TRUNCATE TABLE bdm_datos.mat_info_punto_interes;

  INSERT INTO bdm_datos.mat_info_punto_interes (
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
  FROM bdm_tempo.stg_nov_pinter_nueva n
  LEFT JOIN bdm_tempo.stg_nov_pinter_foto f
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

  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_nueva;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_pinter_foto;

END;
$$;
