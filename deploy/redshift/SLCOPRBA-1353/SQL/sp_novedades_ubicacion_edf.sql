-- Novedades - dominio UBICACION
-- Port de PRO_Novedad_Linea_Ubicacion (Novedad.sql:7303-8887, 1585 lineas).
-- Fuente: edf_views -> bdm_tempo.v_xpm_* y v_rpu_post_unificacion
-- Salida : bdm_tempo.stg_nov_ubica_etapa_9 y stg_nov_ubica_etapa_2
-- Prerequisito: 30_ddl_novedades.sql y el Ordenamiento corrido (orden_prioridad)
--
-- LAS DOS SALIDAS SON CONTRATO PUBLICO. Cinco de los otros procedimientos de
-- Novedades las leen (Novedad.sql:288, 615, 1721, 4808, 5131..6457). Por eso
-- su DDL esta pinada en strct y aqui solo se hace TRUNCATE + INSERT: un CTAS
-- dejaria que el tipo lo infiriera la consulta.
--
-- QUE SE OMITE DEL LEGADO Y POR QUE
--   - Las 28 llamadas a REC_DATOS.SP_EXECSTRING_DES: son SQL dinamico mas
--     log. Aqui el SQL es estatico y el log lo lleva nov_control_etapa.
--   - TMP_UBICA_ETAPA_0 (Novedad.sql:7514 y :8723): se crea, se le recogen
--     estadisticas y se borra sin que ningun FROM la referencie. Codigo
--     muerto; dos pasos de los 28 que no se portan.
--   - COLLECT STATS: no tiene equivalente obligatorio en Redshift.
--
-- CINCO DIVERGENCIAS, TODAS DELIBERADAS Y TODAS ANOTADAS EN SU SITIO
--   1. flag_op repite su CASE en vez de referenciar un alias posterior.
--   2. El watermark sale de nov_control, no de LOG_TD.
--   3. Las columnas sin catalogo entregado salen NULL.
--   4. cod_dw_telefono y cod_dw_direccion_electronica salen NULL.
--   5. reportado_desde y ultimo_reporte son MIN/MAX de fecha_reporte.
--   Cada una se explica donde aparece.
--
-- DOS DECISIONES CERRADAS, Y NO SON DIVERGENCIAS A ELEVAR (SLCOPRBA-1355):
--   1. Las cinco columnas que el legado emite como literales NULL y 0 se
--      reproducen tal cual. NO se pueblan desde la etapa 2.
--   2. ~~La fuente sigue saliendo 'CAM' siempre.~~ **CORREGIDO 2026-10-21
--      (T5, D-NOV-03).** Esta linea afirmaba que el legado emite 'CAM'
--      siempre, y es FALSO: el COALESCE interno mata la homologacion de
--      h2.Descripcion_Hom_Fuente_Linea, pero VFT.DESCRIPCION_FUENTE llega de
--      V_FUENTE y 'CAM' solo sale cuando no hay coincidencia
--      (Novedad.sql:8635). Hoy la fuente se deriva del typeOfData en
--      v_xpm_reporte_relacion_persona_ubica. Lo que SI sigue sin portarse es
--      la homologacion a Linea, que en el legado es codigo muerto.
--   La primera se reproduce del legado tal cual y queda escrita aqui para que
--   nadie la reabra como si fuera un defecto.

CREATE OR REPLACE PROCEDURE bdm_datos.sp_novedades_ubicacion_edf(
    p_modo      VARCHAR,   -- FULL | DELTA (modo efectivo de la corrida)
    p_watermark DATE       -- frontera inferior inclusiva (solo aplica en DELTA)
)
NONATOMIC
LANGUAGE plpgsql
AS $$
BEGIN

  -- ------------------------------------------------------------
  -- Pasos 5 y 6 del legado: el delta de altas y de cambios.
  --
  -- DIVERGENCIA 2, y es la de fondo. El legado deriva las dos tablas de
  -- RELACION_PERSONA_UBICACION por LOTE, LOTE_ACTUALIZACION y
  -- FECHA_MODIFICACION (Novedad.sql:7394-7401 y :7455-7462), contra un
  -- watermark que lee de REC_MTDAT.LOG_TD. Ninguna de esas tres columnas
  -- existe en edf_views, y el watermark de LOG_TD esta inoperativo: la
  -- corrida borra su propio log al arrancar
  -- (P0035_Extractor_Novedades_111.BTQ:64-65), de modo que la lectura
  -- devuelve NULL y TODAS las corridas del legado son FULL.
  --
  -- Aqui la ventana es fecha_relacion_persona_ubicaci contra el watermark de
  -- nov_control, que es la misma que ya usa la Unificacion. Una relacion sin
  -- fecha entra siempre: es lo que hace sp_unificacion_r1_preparar_insumo y
  -- no inventamos una semantica distinta para el mismo dato.
  --
  -- ALTA contra CAMBIO: sin lote_actualizacion no hay forma de distinguirlos
  -- por columna, asi que se distinguen por presencia en la salida anterior.
  -- Lo que ya esta en mat_info_ubicacion y vuelve a entrar es un cambio; lo
  -- que no estaba es un alta. Es la misma pregunta que responde el
  -- LEFT JOIN de Severidad del legado (120.TPT:174-175), hecha aqui en vez
  -- de en la vista de staging.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_flag_op_ubica;
  CREATE TABLE bdm_tempo.stg_nov_flag_op_ubica
  DISTSTYLE KEY DISTKEY(cod_dw_persona_ubic)
  AS
  SELECT rpu.cod_dw_persona_ubic,
         CASE WHEN m.id IS NULL THEN 'I' ELSE 'A' END AS flag_op_delta
  FROM   bdm_tempo.v_xpm_relacion_persona_ubicacion rpu
  LEFT JOIN bdm_datos.mat_info_ubicacion m
         ON m.id = rpu.cod_dw_persona_ubic
  WHERE  rpu.fecha_relacion_persona_ubicaci >= p_watermark;
    -- SLCOPRBA-1450 (2026-12-21): la fecha NULA ya no entra al DELTA. En PDN eran
    -- 161 M relaciones que reentraban en cada corrida sin aportar novedad (contactos
    -- sin contactEventLastUpdated). Las cubre el FULL periodico.

  -- ------------------------------------------------------------
  -- Paso 7 del legado: universo base (TMP_UBICA_ETAPA_1).
  -- Novedad.sql:7578-7597. Los tres filtros son del legado y van literales:
  --   sin unificar o padre, no bloqueada, y con orden de prioridad.
  --
  -- EL ORDEN SE LEE DE bdm_datos.rpu_orden_prioridad EN LAS DOS VIAS, Y ESA
  -- ES LA UNICA LINEA QUE EL ESPEJO MOCK NO SUSTITUYE. Motivo: el
  -- Ordenamiento no tiene espejo de consolidacion -- el mock reutiliza
  -- sp_ordenamiento_consolidacion_edf -- de modo que las dos vias escriben en
  -- esa misma tabla real. Verificado en el banco: tras correr
  -- sp_ordenamiento_ejecucion_mock, rpu_orden_prioridad trae 73000 filas.
  --
  -- NO se usa v_rpu_post_unificacion aunque exista y tenga espejo: su version
  -- mock lee bdm_stage.mock_ord_prioridad, que NADIE llena. Esta declarada en
  -- 05_ddl_ordenamiento_mock.sql y la trunca reset_mock.sql, pero no hay un
  -- solo INSERT contra ella en los tres repos, de modo que
  -- v_mock_rpu_post_unificacion.orden_prioridad es NULL siempre. Es un defecto
  -- preexistente de esa vista, no de este port, y esta anotado como tal.
  -- El MIN por cod_dw_persona_ubic replica lo que hace
  -- 04_vistas_insumo_ordenamiento_edf_views.sql:31-36.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e1_dir;
  CREATE TABLE bdm_tempo.stg_nov_ubica_e1_dir
  DISTSTYLE KEY DISTKEY(cod_dw_persona_ubic)
  AS
  SELECT rpu.cod_dw_persona_ubic,
         pu.orden_prioridad,
         rpu.cod_dw_ubic,
         rpu.cod_dw_direccion_fisica,
         rpu.cod_dw_tipo_ubicacion_dir,
         rpu.id_buro_persona,
         rpu.cod_pin_persona,
         rpu.cod_tipo_ident_fte,
         rpu.ind_unificacion,
         rpu.bloqueado
  FROM   bdm_tempo.v_xpm_relacion_persona_ubicacion rpu
  INNER JOIN ( SELECT cod_dw_persona_ubic, MIN(orden_prioridad) AS orden_prioridad
                 FROM bdm_datos.rpu_orden_prioridad
                GROUP BY 1 ) pu
         ON pu.cod_dw_persona_ubic = rpu.cod_dw_persona_ubic
  -- EL BLOQUEO EXCLUYE EL ID, NO LA FILA, y es literal del legado:
  --   LEFT JOIN V_BLOQUEO BLQ ON RPU.COD_DW_PERSONA_UBIC = BLQ.COD_DW_PERSONA_UBIC
  --   WHERE ... AND BLQ.COD_DW_PERSONA_UBIC IS NULL        (Novedad.sql:7590-7594)
  -- V_BLOQUEO es una tabla aparte con grano por cod_dw_persona_ubic, de modo
  -- que basta estar en ella para que el id entero desaparezca. Aqui el bloqueo
  -- viene como indicador en la propia fila de RPU, y un
  -- COALESCE(rpu.bloqueado,0) = 0 excluiria la FILA dejando pasar a sus
  -- hermanas con el mismo id. No es equivalente: cod_dw_persona_ubic NO es
  -- unico en el datashare -- 568.657 filas para 142.067 ids, ~4:1 -- asi que
  -- esa version era MAS ANCHA que el legado. El anti-join lo corrige.
  -- En el mock no cambia nada: alli el id es unico por construccion.
  -- Fase 1 (incidente de PDN, query 2847210): LAS BLOQUEADAS SALEN DE LA TABLA
  -- DEDICADA, Y AQUI NO ES UNA OPTIMIZACION: ES UNA CORRECCION.
  -- v_xpm_relacion_persona_ubicacion ya lee la base materializada, que se
  -- construye con WHERE COALESCE(bloqueado, 0) = 0, y la otra rama de su UNION
  -- emite el literal 0. O sea que en esa vista bloqueado SOLO PUEDE VALER 0:
  -- este anti-join habia dejado de excluir a nadie, y lo habria hecho en
  -- silencio -- ni una fila perdida, ni un error, y el tablero tampoco lo ve
  -- porque NOV-UB-13 y NOV-UB-15 exigen cero bajas (FLAG_OP = 'E' es codigo
  -- muerto en el AS-IS). stg_ubic_bloqueada es el unico sitio donde el dato
  -- sigue existiendo.
  -- Sigue siendo un ANTI-JOIN por cod_dw_persona_ubic ENTERO, no por fila,
  -- que es la correccion de SLCOPRBA-1355 contra el legado
  -- (Novedad.sql:7590-7594): la tabla guarda el DISTINCT de los ids con alguna
  -- fila bloqueada.
  LEFT JOIN bdm_tempo.stg_ubic_bloqueada blq
         ON blq.cod_dw_persona_ubic = rpu.cod_dw_persona_ubic
  WHERE  (rpu.ind_unificacion IS NULL OR rpu.ind_unificacion = 0)
    AND  blq.cod_dw_persona_ubic IS NULL
    AND  pu.orden_prioridad IS NOT NULL;

  ANALYZE bdm_tempo.stg_nov_ubica_e1_dir;

  -- ------------------------------------------------------------
  -- SLCOPRBA-1450 (tanda B): LOS CANALES ENTRAN COMO FILAS, NO COMO JOIN.
  --
  -- Hasta hoy toda fila de esta cadena era una DIRECCION, y la clase de
  -- mat_info_ubicacion salia de cod_dw_tipo_ubicacion_dir leido como si fuera
  -- el catalogo de canal: las direcciones judiciales (4) y comerciales (5)
  -- aparecian como 'TEL' con una direccion dentro, y no habia ni una fila de
  -- telefono, celular o correo. En el legado NO es el mismo catalogo: el canal
  -- sale de V_TIPO_UBICACION por UEZ.COD_DW_TIPO_UBICACION (Novedad.sql:7678)
  -- y el tipo de direccion de V_TIPO_UBICACION_DIRECCION por
  -- UTP1.COD_DW_TIPO_UBICACION_DIR (:7682). Son dos columnas y dos joins.
  --
  -- Y EN EL LEGADO LOS CANALES SON FILAS DE LA UBICACION: su
  -- UBICACION_ESTANDARIZADA guarda telefonos, celulares y correos junto a las
  -- direcciones, de modo que Texto_Ubicacion de una fila de telefono ES el
  -- telefono. En nuestro modelo la RPU solo tiene direcciones y los canales
  -- viven en contacto_canal, que es otra tabla y otro grano: la unica forma
  -- fiel es traerlos con UNION ALL.
  --
  -- POR QUE SE UNE CONTRA stg_nov_ubica_e1_dir Y NO CONTRA LA RPU, que es lo
  -- que costaria una regresion: v_xpm_relacion_persona_ubicacion NO es unica
  -- por cod_dw_persona_ubic -- lee stg_base_contacto sin agrupar -- y un
  -- INNER JOIN contra ella multiplicaria cada contacto por sus filas hermanas.
  -- Es el mismo fan-out que ya se pago al derivar la clase de
  -- v_xpm_contacto_canal (219.000 filas para 73.000 ids). Uniendo contra la
  -- tabla de direcciones YA depurada se gana, de paso, que los tres filtros
  -- del legado -- no bloqueada, no unificada y orden de prioridad no nulo --
  -- se apliquen sin repetirlos, porque la direccion ya los paso.
  --
  -- Y SE DEDUPLICA CON ROW_NUMBER AUNQUE HOY NO HAGA FALTA: si esa tabla
  -- trajera dos filas con el mismo cod_dw_persona_ubic, el join las
  -- multiplicaria en silencio. Una fila por id, elegida de forma determinista.
  --
  -- LA GEOGRAFIA SE HEREDA DE LA DIRECCION DEL MISMO REPORTE (decision del
  -- usuario, 2026-12-12), y es divergencia nuestra, no paridad: se hereda
  -- porque el canal toma el cod_dw_ubic de su direccion y la etapa 3 resuelve
  -- ciudad, departamento, DANE y geo desde ahi. En el legado esas columnas
  -- vienen en la propia fila.
  --
  -- Y SE DEDUPLICA POR LA LLAVE PROPIA, QUE NO ES PARANOIA: MEDIDO.
  -- La fuente repite filas. En el mock bdm_stage.contacto_canal trae 25.000
  -- filas para 24.400 llaves distintas -- 600 duplicados EXACTOS que siembran
  -- seed_mock_matriz.sql y seed_mock_matriz_ord.sql, defecto preexistente que
  -- nadie habia visto porque el Ordenamiento, su unico lector, agrupa. En la
  -- via real el riesgo es el mismo y por otra via: la vista encadena
  -- xpm -> xpm_location -> contactinformations sin agrupar, de modo que un
  -- mismo contacto que cuelgue de dos location aparece dos veces con el mismo
  -- (id, index). Sin esta ventana, mat_info_ubicacion.id dejaba de ser unico
  -- y el UPSERT del cargador se volvia no determinista.
  --
  -- LA LLAVE ES LA PROPIA DEL CONTACTO (cod_dw_contacto_propio, D-ORD-10), no
  -- la de la direccion: cod_dw_persona_ubic de v_xpm_contacto_canal apunta a
  -- la direccion del reporte a proposito, y con ella mat_info_ubicacion.id
  -- dejaria de ser unico. La de la direccion se arrastra aparte en
  -- cod_dw_persona_ubic_dir, que es lo que une los reportes de la etapa 2.
  --
  -- EL ORDEN DE PRIORIDAD, POR CANAL. rpu_orden_prioridad guarda una fila por
  -- (cod_dw_persona_ubic, canal) -- el Ordenamiento rankea DIR, TEL, CEL y EMA
  -- por separado con sus cuatro SP de scoring -- y esta cadena lo colapsaba
  -- con MIN. Cada canal toma el suyo. LA RAMA DE LAS DIRECCIONES NO SE TOCA:
  -- sigue con el MIN entre canales, para que ni una direccion cambie de orden
  -- ni se pierda por no tener fila 'DIR'. Queda anotado y es medible.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e1;
  CREATE TABLE bdm_tempo.stg_nov_ubica_e1
  DISTSTYLE KEY DISTKEY(cod_dw_persona_ubic)
  AS
  SELECT d.cod_dw_persona_ubic,
         CAST(d.cod_dw_persona_ubic AS BIGINT)   AS cod_dw_persona_ubic_dir,
         CAST(NULL AS VARCHAR(3))                AS canal_contacto,
         CAST(NULL AS VARCHAR(200))              AS valor_contacto,
         d.orden_prioridad,
         d.cod_dw_ubic,
         d.cod_dw_direccion_fisica,
         d.cod_dw_tipo_ubicacion_dir,
         d.id_buro_persona,
         d.cod_pin_persona,
         d.cod_tipo_ident_fte,
         d.ind_unificacion,
         d.bloqueado
  FROM   bdm_tempo.stg_nov_ubica_e1_dir d
  UNION ALL
  -- EL ID DE LA FILA DE CANAL LLEVA EL CANAL DENTRO DEL HASH (PDN 23-dic).
  -- cod_dw_contacto_propio es FNV_HASH(id:index) de la entrada de contacto, y
  -- una MISMA entrada de EDF puede traer direccion y telefono: la fila DIR
  -- (cod_dw_persona_ubic, la misma formula) y la de canal salian con el MISMO
  -- id. En PDN fueron ~50,8 M ids repetidos sobre 697 M filas (en DEV, cero).
  -- Con id repetido el cargador, que borra por id, se llevaba la fila de canal
  -- al actualizar la direccion, y el exportador chocaba de llave. El canal en
  -- el hash separa las dos filas; la direccion conserva su id de siempre.
  SELECT CAST(FNV_HASH(CAST(cc.cod_dw_contacto_propio AS VARCHAR) || ':' || cc.canal) AS BIGINT)
                                                         AS cod_dw_persona_ubic,
         CAST(d.cod_dw_persona_ubic AS BIGINT)           AS cod_dw_persona_ubic_dir,
         CAST(cc.canal AS VARCHAR(3))                    AS canal_contacto,
         CAST(cc.valor_contacto AS VARCHAR(200))         AS valor_contacto,
         COALESCE(pc.orden_prioridad, d.orden_prioridad) AS orden_prioridad,
         d.cod_dw_ubic,
         d.cod_dw_direccion_fisica,
         d.cod_dw_tipo_ubicacion_dir,
         d.id_buro_persona,
         d.cod_pin_persona,
         d.cod_tipo_ident_fte,
         d.ind_unificacion,
         d.bloqueado
  FROM   ( SELECT c0.cod_dw_contacto_propio,
                  c0.cod_dw_persona_ubic,
                  c0.canal,
                  c0.valor_contacto,
                  ROW_NUMBER() OVER (
                    PARTITION BY c0.cod_dw_contacto_propio
                    ORDER BY c0.cod_dw_persona_ubic, c0.canal ) AS rn
             FROM bdm_tempo.v_xpm_contacto_canal c0 ) cc
  INNER JOIN ( SELECT dd.*,
                      ROW_NUMBER() OVER (
                        PARTITION BY dd.cod_dw_persona_ubic
                        ORDER BY dd.orden_prioridad, dd.cod_dw_ubic ) AS rn
                 FROM bdm_tempo.stg_nov_ubica_e1_dir dd ) d
         ON  d.cod_dw_persona_ubic = cc.cod_dw_persona_ubic
         AND d.rn = 1
  LEFT JOIN ( SELECT cod_dw_persona_ubic, canal,
                     MIN(orden_prioridad) AS orden_prioridad
                FROM bdm_datos.rpu_orden_prioridad
               WHERE canal IS NOT NULL
               GROUP BY 1, 2 ) pc
         ON  pc.cod_dw_persona_ubic = cc.cod_dw_persona_ubic
         AND pc.canal               = cc.canal
  WHERE  cc.rn = 1
    AND  cc.canal IS NOT NULL
    AND  cc.canal <> 'DIR'
    AND  NULLIF(TRIM(cc.valor_contacto), '') IS NOT NULL;

  ANALYZE bdm_tempo.stg_nov_ubica_e1;

  -- ------------------------------------------------------------
  -- Paso 9 del legado: enriquecimiento de ubicacion (TMP_UBICA_ETAPA_3).
  -- Novedad.sql:7652-7686.
  --
  -- El INNER JOIN con V_GESTION_REGISTRO filtrando 'VALIDA' es del legado y
  -- descarta filas (Novedad.sql:7679-7680). Esta frase decia que se portaba
  -- como predicado y no habia ninguno. 2026-10-20 (D-EDF-12): ahora si, sobre
  -- la gestion del LUGAR, que sale del score de estandarizacion (>= 0.80).
  -- DIVERGENCIA DECIDIDA: el legado tambien descarta la ubicacion sin
  -- gestion, porque es un INNER JOIN; aqui pasa. En EDF las direcciones de
  -- suscriptor no traen score (C24) y exigirlo las sacaria todas.
  --
  -- DIVERGENCIA 3, primera aparicion. En el legado la ciudad, el departamento
  -- y el codigo DANE salen de V_GEOGRAFIA. Aqui salen del propio datashare:
  -- cod_dw_ciudad ES standardizeddanecode (02_vistas_insumo_edf_views.sql:52)
  -- y municipio y departamento vienen estandarizados en la misma vista. Es
  -- mejor dato, no peor: V_GEOGRAFIA llego truncado a 1000 filas.
  --
  -- EL CANAL (descripcion_tipo_ubicacion) SALE DEL TIPO DE LA PROPIA
  -- UBICACION, Y NUNCA DE UN JOIN. El legado lo trae de V_TIPO_UBICACION
  -- unido por UEZ.COD_DW_TIPO_UBICACION (Novedad.sql:7678), que es un
  -- atributo 1:1 de la ubicacion.
  --
  -- SE PROBO DERIVARLO DE v_xpm_contacto_canal Y ESTA MAL POR DOS MOTIVOS.
  -- Medido en el banco: esa vista tiene TRES filas por cod_dw_persona_ubic,
  -- una por canal (contact_type 4, 9 y 10), de modo que el join multiplicaba
  -- la etapa 9 por tres -- 219000 filas para 73000 ids -- que es exactamente
  -- el riesgo de cardinalidad que el legado tampoco acota. Y ademas es otra
  -- pregunta: contacto_canal dice que canales tiene una persona-ubicacion,
  -- no que clase de ubicacion es.
  --
  -- EN NUESTRO MODELO TODA FILA DE RPU ES UNA DIRECCION. Los telefonos, los
  -- celulares y los correos no son filas de relacion_persona_ubicacion: viven
  -- en contacto_canal, que es otra tabla y otro grano. Portar las clases TEL,
  -- CEL y EMAIL exige traerla como FILAS ADICIONALES con UNION ALL, no como
  -- join, y eso cambia el grano del contrato. Queda para la tanda siguiente;
  -- por ahora la clase es DIR y el criterio NOV-UB-07 lo dice.
  --
  -- descripcion_tipo_ubicacion_dir si sale de catalogo, pero OJO: nuestro
  -- bdm_datos.tipo_ubicacion_dir tiene llaves 1..7 y las reales son de cinco
  -- digitos (21478, 21426, 21461...). Esta documentado en
  -- dt/docs/HALLAZGOS_CATALOGOS_REALES.md y la decision tomada fue documentar
  -- y no corregir, porque cambia resultados de procesos ya certificados.
  -- Contra datos reales las banderas es_tipo_* saldran en 0 hasta que se
  -- reconcilie ese catalogo.
  --
  -- zona y tipo de via no tienen catalogo entregado: ver la etapa 9.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e3;
  CREATE TABLE bdm_tempo.stg_nov_ubica_e3
  DISTSTYLE KEY DISTKEY(cod_dw_persona_ubic)
  AS
  SELECT e1.cod_dw_persona_ubic,
         e1.cod_dw_persona_ubic_dir,
         e1.canal_contacto,
         e1.orden_prioridad,
         e1.cod_dw_ubic,
         e1.cod_dw_direccion_fisica,
         e1.cod_dw_tipo_ubicacion_dir,
         e1.id_buro_persona,
         e1.cod_pin_persona,
         e1.cod_tipo_ident_fte,
         e1.ind_unificacion,
         -- SLCOPRBA-1450 (tanda B): el texto de una fila de CANAL es el valor
         -- del contacto, no el de la direccion a la que se vincula. Asi la
         -- etapa 9 publica el dato correcto SIN TOCAR UNA LINEA de su INSERT:
         -- su CASE ya emite texto_ubicacion para todo lo que no es
         -- 'Geografica' (Novedad.sql:8349), porque en el legado el
         -- Texto_Ubicacion de una fila de telefono ES el telefono.
         CAST(CASE WHEN e1.canal_contacto IS NULL
                   THEN TRIM(COALESCE(ue.texto_ubicacion, ' '))
                   ELSE e1.valor_contacto
              END AS VARCHAR(500))                     AS texto_ubicacion,
         ue.cod_dw_ciudad,
         CAST(ue.cod_dw_ciudad AS VARCHAR(20))          AS codigo_dane,
         -- SLCOPRBA-1450 (tanda B): EL CANAL SALE DE LA FILA, NO DEL TIPO DE
         -- DIRECCION. Esta expresion leia cod_dw_tipo_ubicacion, que es
         -- cod_dw_tipo_ubicacion_dir renombrado
         -- (02_vistas_insumo_edf_views.sql:472) y cuyo catalogo es
         -- 1=RES 2=LAB 3=CRR 4=JUD 5=CCL (01_ddl_unificacion_direccion.sql):
         -- el 4 y el 5 son DIRECCIONES y salian como 'Telefono', y las ramas
         -- 9 y 10 eran inalcanzables porque ese catalogo no tiene esos
         -- codigos. Ahora toda fila de la RPU es 'Geografica' -- en nuestro
         -- modelo toda fila de RPU es una direccion -- y el canal lo trae la
         -- rama del UNION ALL. El tipo de direccion sigue vivo y aparte, en
         -- descripcion_tipo_ubicacion_dir, que es su catalogo de verdad.
         CAST(CASE WHEN e1.canal_contacto = 'CEL' THEN 'Celular'
                   WHEN e1.canal_contacto = 'EMA' THEN 'Mail'
                   WHEN e1.canal_contacto = 'TEL' THEN 'Telefono'
                   ELSE 'Geografica'
              END AS VARCHAR(20))                      AS descripcion_tipo_ubicacion,
         tud.descripcion_tipo_ubicacion_dir,
         CAST(ue.municipio    AS VARCHAR(30))           AS ciudad,
         CAST(ue.departamento AS VARCHAR(30))           AS departamento,
         -- 2026-12-13 (SLCOPRBA-1450): las tres columnas que EDF SI publica y
         -- que esta etapa 9 emitia como CAST(NULL). Vienen del mismo 'ue' que
         -- la ciudad y el departamento, ya con su guarda de forma puesta en
         -- la vista (02_vistas_insumo_edf_views.sql). Aqui viajan crudas; el
         -- CASE por canal se aplica donde se emiten, con latitud y longitud.
         ue.barrio,
         ue.codigo_postal,
         ue.localidad,
         ue.estrato,
         -- 2026-12-13 (SLCOPRBA-1450): la FORMA de la direccion estandarizada
         -- (standardizedtipo: VIA, MANZANA, RURAL, DESCRIPTIVE, UNDETERMINED).
         -- De aqui sale la zona en la etapa 9.
         CAST(UPPER(TRIM(ue.tipo_ubicacion)) AS VARCHAR(20))  AS forma_direccion
  FROM   bdm_tempo.stg_nov_ubica_e1 e1
  INNER JOIN bdm_tempo.v_xpm_ubicacion_estandarizada ue
         ON ue.cod_dw_ubic = e1.cod_dw_ubic
  LEFT JOIN bdm_datos.tipo_ubicacion_dir tud
         ON tud.cod_dw_tipo_ubicacion_dir = e1.cod_dw_tipo_ubicacion_dir
  WHERE  COALESCE(ue.descripcion_gestion_registro, 'VALIDA') = 'VALIDA';

  -- ------------------------------------------------------------
  -- Pasos 11 y 12 del legado: la direccion fisica (TMP_UBICA_ETAPA_41 y _4).
  -- Novedad.sql:7747-7780 y :7834.
  --
  -- El legado parte en dos: una tabla solo con las direcciones fisicas
  -- (cod_dw_direccion_fisica > -1) y otra que la reintegra por LEFT JOIN.
  -- El resultado neto es un LEFT JOIN con ese predicado dentro, y asi se
  -- escribe: dos materializaciones para un LEFT JOIN son coste sin efecto.
  --
  -- dato = texto de ubicacion mas complemento, con TRIM, igual que :7772.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e4;
  CREATE TABLE bdm_tempo.stg_nov_ubica_e4
  DISTSTYLE KEY DISTKEY(cod_dw_persona_ubic)
  AS
  SELECT e3.cod_dw_persona_ubic,
         e3.cod_dw_persona_ubic_dir,
         e3.canal_contacto,
         e3.orden_prioridad,
         e3.cod_dw_ubic,
         e3.cod_dw_direccion_fisica,
         e3.cod_dw_tipo_ubicacion_dir,
         e3.id_buro_persona,
         e3.cod_pin_persona,
         e3.cod_tipo_ident_fte,
         e3.ind_unificacion,
         e3.texto_ubicacion,
         e3.cod_dw_ciudad,
         e3.codigo_dane,
         e3.descripcion_tipo_ubicacion,
         e3.descripcion_tipo_ubicacion_dir,
         e3.ciudad,
         e3.departamento,
         -- 2026-12-13 (SLCOPRBA-1450): la guarda "solo la direccion" de
         -- barrio, codigo postal, localidad y estrato se aplica AQUI y no en
         -- e6. e6 es SELECT e4.* y volver a emitirlas alli daba
         -- "column name barrio is duplicated" (42701) en la primera corrida
         -- real desde el Framework. El motivo de la guarda esta en e6.
         CASE WHEN e3.canal_contacto IS NULL THEN e3.barrio        END AS barrio,
         CASE WHEN e3.canal_contacto IS NULL THEN e3.codigo_postal END AS codigo_postal,
         CASE WHEN e3.canal_contacto IS NULL THEN e3.localidad     END AS localidad,
         CASE WHEN e3.canal_contacto IS NULL THEN e3.estrato       END AS estrato,
         CASE WHEN e3.canal_contacto IS NULL THEN e3.forma_direccion END AS forma_direccion,
         -- SLCOPRBA-1450 (tanda B): el complemento es de la direccion. Pegarlo
         -- a un telefono daria '3101234567 APTO 201'. El predicado del LEFT
         -- JOIN lo deja fuera, y aqui se emite NULL para que no se arrastre.
         CASE WHEN e3.canal_contacto IS NULL
              THEN TRIM(df.complemento) END                             AS complemento,
         CAST(CASE WHEN e3.canal_contacto IS NULL
                   THEN TRIM(e3.texto_ubicacion || ' ' || COALESCE(df.complemento,' '))
                   ELSE e3.texto_ubicacion
              END AS VARCHAR(500))                                      AS dato
  FROM   bdm_tempo.stg_nov_ubica_e3 e3
  LEFT JOIN bdm_tempo.v_xpm_direccion_fisica df
         ON df.cod_dw_direccion_fisica = e3.cod_dw_direccion_fisica
        AND df.cod_dw_ubic             = e3.cod_dw_ubic
        AND e3.cod_dw_direccion_fisica > -1
        AND e3.canal_contacto IS NULL;

  -- ------------------------------------------------------------
  -- Paso 15 del legado: atributos geograficos (TMP_UBICA_ETAPA_6).
  -- Novedad.sql:8031-8070.
  --
  -- DIVERGENCIA 3, segunda aparicion, y es la que mas duele.
  -- El legado toma latitud, longitud, barrio, localidad y codigo postal de
  -- RELACION_UBICAC_ESTANDAR_GEO, y el estrato de V_ESTRATO_DIRECCION. En
  -- Redshift el equivalente es bdm_datos.geo_atributos, que declara barrio y
  -- estrato y NUNCA LOS ESCRIBE: su posicion en el contrato de 32 columnas no
  -- esta pinada (sp_geo_cargar_georreferenciacion.sql:443-446). Localidad y
  -- codigo postal ni siquiera tienen columna.
  --
  -- Las cuatro salen NULL, visibles y justificadas. Latitud y longitud si
  -- salen. El desbloqueo es una peticion del contrato Salida_Geo, no codigo.
  -- Los criterios NOV-UB-21 y NOV-UB-22 estan BLOQUEADO por esto.
  --
  -- El LEFT JOIN toma la fila de lote mas alto con coordenadas, igual que
  -- hace v_xpm_ubicacion_estandarizada (02_vistas_insumo_edf_views.sql:258).
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e6;
  CREATE TABLE bdm_tempo.stg_nov_ubica_e6
  DISTSTYLE KEY DISTKEY(cod_dw_persona_ubic)
  AS
  SELECT e4.*,
         -- Sin CAST: geo_atributos ya las trae en DECIMAL(10,6), que es el
         -- tipo del contrato desde la politica de tipos de SLCOPRBA-1355.
         --
         -- LAS COORDENADAS SON SOLO DE LA DIRECCION (2026-12-13). Un telefono
         -- o un correo no tiene coordenada propia: la rama B3 le hereda la
         -- direccion de la que cuelga (d.cod_dw_ubic), y dos contactos con el
         -- MISMO valor_contacto pueden colgar de direcciones distintas. La
         -- agregada agrupa por (persona, dato, codigo_dane, ciudad,
         -- departamento) -- sin cod_dw_persona_ubic --, de modo que esos dos
         -- caen en la MISMA llave con latitud distinta, a11 devuelve dos filas
         -- por llave (agrupa por latitud, sp_novedades_ubi_agregada_edf.sql:342-344)
         -- y FINAL_1 las propaga: medido en DEV, 11.432 duplicados en los tres
         -- canales y CERO en DIR. Heredar la coordenada era inventar dato.
         CASE WHEN e4.canal_contacto IS NULL THEN g.latitud  END AS latitud,
         CASE WHEN e4.canal_contacto IS NULL THEN g.longitud END AS longitud
         -- 2026-12-13 (SLCOPRBA-1450): BARRIO, CODIGO POSTAL Y ESTRATO DEJAN
         -- DE SER NULL LITERAL. Las tres estaban marcadas BLOQUEADA y las
         -- tres existen en el datashare, medidas contra el catalogo de DEV
         -- (docs/edf_views/svv_all_columns_2026-10-20.csv): contactneighborhood
         -- y contactzipcode en xpm_location_val_contactinformations, y
         -- location.val.stratum en xpm_location. La guarda de forma de cada
         -- una vive en 02_vistas_insumo_edf_views.sql, no aqui.
         --
         -- VAN SOLO PARA LA DIRECCION, Y NO ES UNA PRECAUCION: las tres
         -- agrupan en un grano de la agregada que NO esta en la llave de
         -- siete del cargador -- barrio en sp_novedades_ubi_agregada_edf.sql:324,
         -- estrato en a9 (:305-307), codigo_postal en a11 (:342-344) --, de
         -- modo que heredarlas a un canal reabre exactamente los 11.432
         -- duplicados que se cerraron esta manana con latitud y longitud. Un
         -- telefono cuelga de varias direcciones y cada una trae su barrio.
         --
         -- localidad SIGUE EN NULL y ahora con el motivo medido: cero
         -- coincidencias de localidad / locality / comuna en las 1.071
         -- columnas del catalogo de DEV. No es que falte buscarla.
         -- 2026-12-13: localidad DEJA DE ESTAR BLOQUEADA. El comentario que
         -- esta linea tenia hace una hora -- "no existe en edf_views" -- era
         -- FALSO y salia de una busqueda por palabra: la columna se llama
         -- contactburroughs, el ingles de borough, y aparecio al listar las
         -- 27 columnas de la tabla. 36.169 filas reales en DEV (3,4%), con
         -- las localidades de Bogota dentro.
         -- Las cuatro viajan en e4.* YA con la guarda puesta (ver e4).
  FROM   bdm_tempo.stg_nov_ubica_e4 e4
  LEFT JOIN (
    SELECT cod_dw_ubic, latitud, longitud
    FROM ( SELECT cod_dw_ubic, latitud, longitud,
                  ROW_NUMBER() OVER (PARTITION BY cod_dw_ubic
                                     ORDER BY lote DESC NULLS LAST) AS rn
             FROM bdm_datos.geo_atributos
            WHERE latitud IS NOT NULL AND longitud IS NOT NULL ) z
    WHERE rn = 1
  ) g ON g.cod_dw_ubic = e4.cod_dw_ubic;

  -- ------------------------------------------------------------
  -- Paso 21 del legado: la salida principal (TMP_UBICA_ETAPA_9).
  -- Novedad.sql:8342-8420.
  --
  -- Los pasos 13, 17 y 19 del legado (indicativo, tipo de cuenta, y las dos
  -- homologaciones de tipo y zona) se colapsan aqui porque los cuatro
  -- catalogos que necesitan no se entregaron. Materializar tres tablas para
  -- escribir NULL seria coste sin informacion. Lo que falta, nombrado:
  --   V_TELEFONO_FIJO          -> indicativo      (NOV-UB-19)
  --   V_TIPO_CORREO            -> tipo_cuenta     (NOV-UB-20)
  --   V_Hom_TipoUbic_Dir_Linea -> tipo            (NOV-UB-16, LLEGO 2026-12-16: se une abajo)
  --   V_Hom_Zona_Linea         -> zona            (NOV-UB-17)
  --   V_Hom_Tip_Ident_Linea    -> tipo_identif.   (NOV-UB-18)
  --
  -- DIVERGENCIA 1, la de sintaxis. El legado escribe
  --   CASE WHEN V_CARGA_FULL IS NULL THEN 'I' ELSE FLAG_OP1 END AS FLAG_OP
  -- y define FLAG_OP1 dos lineas mas abajo, en el mismo SELECT
  -- (Novedad.sql:8392-8396). Teradata resuelve el alias; Redshift no. El CASE
  -- se repite entero, que es la traduccion fiel y no cambia el resultado.
  --
  -- DIVERGENCIA 4. cod_dw_telefono y cod_dw_direccion_electronica no existen
  -- en edf_views: alli la ubicacion es un contacto tipado, no tres llaves
  -- separadas. Salen NULL.
  --
  -- SEXTA TRAMPA DEL LEGADO, Y ES LA QUE MAS ENGANA: flag_op = 'E' ES CODIGO
  -- MUERTO, y con el la unica via de BAJA de MAT_INFO_UBICACION.
  --
  -- La rama existe y se lee bien (Novedad.sql:8393):
  --     CASE WHEN BLQ.FECHA_BLOQUEO = DATE - INTERVAL '1' DAY THEN 'E' ...
  -- con LEFT JOIN V_BLOQUEO BLQ ON UTP8.COD_DW_PERSONA_UBIC = BLQ.COD_... (:8416).
  -- Pero la etapa 1 ya hizo el ANTI-JOIN contra ESA MISMA TABLA y ESA MISMA
  -- LLAVE (:7590-7594): todo id presente en V_BLOQUEO quedo fuera. De modo que
  -- en la etapa 9 BLQ.FECHA_BLOQUEO es NULL SIEMPRE, la comparacion nunca da
  -- TRUE y 'E' no se emite jamas.
  --
  -- Y arrastra al TPT: Severidad = 2 -- el borrado -- sale UNICAMENTE de
  -- WHEN STG.FLAG_OP = 'E' THEN 2 (120.TPT:163). Sin 'E' no hay Severidad 2,
  -- y el UPSERT de 130.TPT nunca borra una fila. El AS-IS solo inserta y
  -- actualiza.
  --
  -- SE PORTA LITERAL, igual que las otras cinco trampas y por el mismo
  -- criterio (decision SLCOPRBA-1355): la rama se escribe, y como el
  -- anti-join de arriba reproduce el del legado, aqui tampoco se emite nunca.
  -- NO es un defecto del port, y NOV-UB-13 / NOV-UB-15 no se "arreglan"
  -- sembrando un arquetipo de bajas: no les falta dato, verifican una rama
  -- que el legado no puede tomar.
  --
  -- Lo que si es nuestro y se anota: el legado exige ademas que el bloqueo
  -- sea de AYER, y nuestra vista expone el indicador sin fecha. Si algun dia
  -- la etapa 1 dejara de excluir el id, nuestra condicion seria mas ancha.
  -- ------------------------------------------------------------
  TRUNCATE TABLE bdm_tempo.stg_nov_ubica_etapa_9;

  INSERT INTO bdm_tempo.stg_nov_ubica_etapa_9 (
    cod_tipo_ident_fte, tipo_identificacion, numero_identificacion, id, orden,
    indicativo, dato, estrato, tipo, zona, ciudad, departamento,
    longitud, latitud, reportado_desde, ultimo_reporte, fuente,
    numero_reportes, numero_entidades, barrio, localidad, codigo_postal,
    clase, info_basica, codigo_dane,
    es_tipo_crr, es_tipo_res, es_tipo_ppl, es_tipo_agn, es_tipo_suc,
    es_tipo_est, es_tipo_cdi, es_tipo_lab, tipo_cuenta,
    cod_dw_ubic, cod_dw_direccion_fisica, cod_dw_telefono,
    cod_dw_direccion_electronica, ind_unificacion, cod_dw_tipo_ubicacion_dir,
    cod_pin_persona, flag_op
  )
  SELECT
    CAST(e6.cod_tipo_ident_fte AS VARCHAR(20)),
    -- 2026-10-21 (NOV-UB-18): YA NO ES NULL. El catalogo
    -- V_Hom_Tip_Ident_Linea llego y este es el join del legado.
    CAST(hti.descripcion AS VARCHAR(30))                AS tipo_identificacion,
    e6.cod_pin_persona                                  AS numero_identificacion,
    e6.cod_dw_persona_ubic                              AS id,
    e6.orden_prioridad                                  AS orden,
    -- 2026-12-13 (SLCOPRBA-1450): EL INDICATIVO SALE DEL PROPIO NUMERO, NO
    -- DE UN CATALOGO. Desde 2022 el fijo colombiano son 10 digitos, 60X mas
    -- siete, de modo que el codigo de area ya viaja dentro. Medido en DEV
    -- sobre las 20.522 filas TEL: 3.399 (16,6%) lo traen, y los SEIS
    -- indicativos que salen son reales y correctos -- 605 Caribe, 601 Bogota,
    -- 604 Antioquia, 606 Eje cafetero, 602 Valle, 607 Santanderes --, sin un
    -- solo prefijo accidental.
    --
    -- EL 79,7% RESTANTE SON NUMEROS DE 7 DIGITOS, el formato anterior a 2022,
    -- y SE QUEDAN EN NULL A PROPOSITO. Se midio el plan B -- un mapa
    -- departamento -> indicativo -- y CUBRE 619 de 16.858 (3,7%): el
    -- departamento de la fila es el de la DIRECCION de la que la tanda B lo
    -- hereda, no el del telefono, de modo que Bogota sale con CINCO
    -- indicativos y Atlantico con DOS. Un fijo de Bogota reportado en una
    -- direccion de Barranquilla es normal, no un error, y el mapa le habria
    -- puesto 605: PEOR QUE NULL. El legado lo resuelve con
    -- V_TELEFONO_FIJO.COD_AREA, que es el area DEL TELEFONO (Novedad.sql:7968),
    -- y esa llave (cod_dw_telefono) no existe en edf_views.
    --
    -- NO LLEVA CAST A ENTERO, de modo que la familia D-DEMO-01 no aplica:
    -- LEFT() sobre texto no puede desbordar y LEN tampoco. La guarda de
    -- longitud elige la rama, no protege un cast.
    CAST(CASE WHEN e6.descripcion_tipo_ubicacion = 'Telefono'
               AND e6.texto_ubicacion ~ '^[0-9]+$'
               AND LEN(e6.texto_ubicacion) = 10
               AND LEFT(e6.texto_ubicacion, 2) = '60'
              THEN LEFT(e6.texto_ubicacion, 3)
         END AS VARCHAR(20))                            AS indicativo,
    CAST(CASE WHEN e6.descripcion_tipo_ubicacion = 'Geografica'
              THEN e6.dato ELSE e6.texto_ubicacion END AS VARCHAR(201))  AS dato,
    e6.estrato,
    -- 2026-12-16 (NOV-UB-16): YA NO ES NULL. Llego el CSV de
    -- V_Hom_TipoUbic_Dir_Linea (bdm_datos.catalogo_hom_tipoubic_dir) y se
    -- cablea como el legado: LEFT JOIN por la descripcion del tipo de
    -- direccion (Novedad.sql:8279) y vacio para Celular y Mail
    -- (Novedad.sql:8274). JUD y DIR no tienen fila y salen NULL, igual que
    -- en el legado. Las filas de Telefono toman el tipo de la direccion que
    -- heredan (tanda B3): el legado tambien las homologa.
    CAST(CASE WHEN e6.descripcion_tipo_ubicacion IN ('Celular', 'Mail') THEN ''
              ELSE htu.descripcion
         END AS VARCHAR(30))                            AS tipo,
    -- zona: 2026-12-13 (SLCOPRBA-1450), DECISION DE NEGOCIO (Francisco):
    -- se DERIVA de la forma de la direccion estandarizada (standardizedtipo),
    -- RURAL -> 'RUR', VIA y MANZANA -> 'URB', el resto NULL. Codigos URB/RUR
    -- del helper del host de HDC (Confluence CCH 603075232, sec. 3.5).
    --
    -- ES DIVERGENCIA ACEPTADA, NO PARIDAD: el legado une por catalogo
    -- (Novedad.sql:7671-7672, :7683) y su llave cod_dw_zona_ubicacion no
    -- existe en edf_views.
    --
    -- NO SE USA LA REGLA DEL DANE ('termina en 000' -> urbano), MEDIDO EN DEV:
    -- de las 10.997 RURAL, el 92% salia urbano por DANE. cod_dw_ciudad cae a
    -- citycode * 1000 o al catalogo de cabeceras cuando EDF no estandariza el
    -- DANE (02_vistas_insumo_edf_views.sql, cod_dw_ciudad), y esas dos ramas
    -- terminan en 000 POR CONSTRUCCION: la regla mediria como armamos el codigo.
    -- Las VIA de centros poblados (39.016 en DEV) van URB: manda la forma.
    --
    -- SOLO DIRECCIONES: forma_direccion es NULL en los canales desde e4, por
    -- el mismo motivo que latitud/longitud (zona agrupa en a9 de la agregada).
    CAST(CASE WHEN e6.forma_direccion = 'RURAL'              THEN 'RUR'
              WHEN e6.forma_direccion IN ('VIA', 'MANZANA')  THEN 'URB'
         END AS VARCHAR(30))                            AS zona,
    -- 2026-10-21 (D-NOV-05): el centinela '' del legado, COALESCE(CIUDAD,'')
    -- y COALESCE(DEPARTAMENTO,'') (Novedad.sql:8354-8355). Con NULL la etapa 2
    -- no casaba con la agregacion por igualdad y dejaba los dos contadores en
    -- NULL; con '' casa, igual que en el legado.
    COALESCE(e6.ciudad, '')                             AS ciudad,
    COALESCE(e6.departamento, '')                       AS departamento,
    e6.longitud,
    e6.latitud,
    -- Las cinco que el legado emite como literales por esta ruta
    -- (Novedad.sql:8358-8363). Sus valores reales viven en la etapa 2.
    CAST(NULL AS DATE)                                  AS reportado_desde,
    CAST(NULL AS DATE)                                  AS ultimo_reporte,
    CAST(NULL AS INTEGER)                               AS fuente,
    0                                                   AS numero_reportes,
    0                                                   AS numero_entidades,
    e6.barrio,
    e6.localidad,
    e6.codigo_postal,
    CAST(CASE WHEN e6.descripcion_tipo_ubicacion = 'Celular'    THEN 'CEL'
              WHEN e6.descripcion_tipo_ubicacion = 'Mail'       THEN 'EMAIL'
              WHEN e6.descripcion_tipo_ubicacion = 'Geografica' THEN 'DIR'
              WHEN e6.descripcion_tipo_ubicacion = 'Telefono'   THEN 'TEL'
         END AS VARCHAR(5))                             AS clase,
    -- 2026-10-20 (D-NOV-04): BIGINT. id_buro_persona es FNV_HASH(pin), de 64
    -- bits; el CAST a INTEGER abortaba con cualquier dato real.
    CAST(e6.id_buro_persona AS BIGINT)                  AS info_basica,
    COALESCE(e6.codigo_dane, '-1')                      AS codigo_dane,
    CASE WHEN e6.descripcion_tipo_ubicacion_dir = 'CRR' THEN '1' ELSE '0' END AS es_tipo_crr,
    CASE WHEN e6.descripcion_tipo_ubicacion_dir = 'RES' THEN '1' ELSE '0' END AS es_tipo_res,
    CAST(NULL AS VARCHAR(1))                            AS es_tipo_ppl,  -- NULL literal en el legado
    CAST(NULL AS VARCHAR(1))                            AS es_tipo_agn,  -- NULL literal en el legado
    CAST(NULL AS VARCHAR(1))                            AS es_tipo_suc,  -- NULL literal en el legado
    CAST(NULL AS VARCHAR(1))                            AS es_tipo_est,  -- NULL literal en el legado
    CAST(NULL AS VARCHAR(1))                            AS es_tipo_cdi,  -- NULL literal en el legado
    CASE WHEN e6.descripcion_tipo_ubicacion_dir = 'LAB' THEN '1' ELSE '0' END AS es_tipo_lab,
    -- tipo_cuenta: NULL POR DISENO Y DECISION CERRADA (2026-12-13, usuario).
    -- NO ES QUE FALTE UN CATALOGO: SON DOS SALTOS Y EL PRIMERO NO SE PUEDE
    -- DAR. El legado hace (Novedad.sql:8170-8173):
    --   TMP_UBICA_ETAPA_6.COD_DW_UBIC
    --     -> V_DIRECCION_ELECTRONICA  por COD_DW_UBIC        -> COD_DW_TIPO_CORREO
    --       -> V_TIPO_CORREO          por COD_DW_TIPO_CORREO -> DESCRIPCION_TIPO_CORREO
    -- V_DIRECCION_ELECTRONICA no es un catalogo de dominio: es una RELACION
    -- de dato, una fila por ubicacion. Y su llave, COD_DW_UBIC, es el
    -- surrogate del DWH de Teradata, mientras que el NUESTRO es un hash
    -- propio -- FNV_HASH(texto estandarizado || '|' || DANE),
    -- 02_vistas_insumo_edf_views.sql --, de modo que aunque EDF publicara esa
    -- relacion tal cual, sus llaves no casarian con las nuestras. Es el mismo
    -- bloqueo que COD_DW_ACT_ECONO_CIIU en el CIIU: el join del legado va por
    -- un surrogate del DWH que nosotros no tenemos ni podemos derivar.
    -- LO UNICO QUE LO DESBLOQUEARIA es que EDF publique el tipo del correo
    -- COLGADO DEL CONTACTO, por (id, index), que es la llave que SI
    -- compartimos -- exactamente como ya hace con contacttype.
    -- MEDIDO, NO SUPUESTO, sobre las 1.071 columnas del catalogo de DEV: 57
    -- llevan type/tipo y NINGUNA es el tipo de un correo -- las de cuenta son
    -- financieras (accounttype, subaccounttype, typeofcredit). Y el candidato
    -- que parecia servir murio medido: el contacttype de las filas con '@'
    -- vale 10 en el 99,95% (195.643 de 195.744), que es un codigo de CANAL.
    -- NO SE LE PIDE NADA A NADIE POR ESTA COLUMNA. Es el hermano del
    -- indicativo, donde la llave que faltaba era cod_dw_telefono: alli se
    -- salvo porque el dato viajaba dentro del propio numero, y aqui no hay
    -- equivalente.
    CAST(NULL AS VARCHAR(1))                            AS tipo_cuenta,  -- NULL POR DISENO: ver la nota de arriba
    e6.cod_dw_ubic,
    e6.cod_dw_direccion_fisica,
    CAST(NULL AS BIGINT)                                AS cod_dw_telefono,              -- sin origen en edf_views
    CAST(NULL AS BIGINT)                                AS cod_dw_direccion_electronica, -- sin origen en edf_views
    e6.ind_unificacion,
    e6.cod_dw_tipo_ubicacion_dir,
    e6.cod_pin_persona,
    -- SLCOPRBA-1450 (tanda B): LA VENTANA SE HEREDA DE LA DIRECCION Y LA
    -- ETIQUETA I/A SALE DE LA LLAVE PROPIA. stg_nov_flag_op_ubica se
    -- construye antes del UNION ALL y solo tiene filas de la RPU, de modo que
    -- con el id propio un canal no encontraba nada y salia con flag_op NULL en
    -- DELTA -- sin error y sin perder la fila, que es la clase de defecto que
    -- esta bitacora ya pago tres veces. La pertenencia a la ventana es de la
    -- direccion (si ella entro, su telefono tambien) y el 'I' o 'A' es del
    -- propio contacto: nuevo si su id no esta todavia en mat_info_ubicacion.
    -- PARA UNA DIRECCION LAS DOS LLAVES SON LA MISMA y el resultado es
    -- identico al de antes de este commit.
    CAST(CASE
      WHEN p_modo = 'FULL'            THEN 'I'
      WHEN b.bloqueado = 1            THEN 'E'
      WHEN f.flag_op_delta IS NOT NULL
           THEN CASE WHEN mi.id IS NULL THEN 'I' ELSE 'A' END
    END AS VARCHAR(1))                                  AS flag_op
  FROM bdm_tempo.stg_nov_ubica_e6 e6
  -- El catalogo del tipo de identificacion. LEFT JOIN: un tipo fuera del
  -- catalogo sale NULL y NO pierde la ubicacion, que es lo que hace el legado.
  LEFT JOIN bdm_datos.catalogo_hom_tipo_ident hti
         ON hti.valor_fuente = CAST(e6.cod_tipo_ident_fte AS VARCHAR(20))
  -- El catalogo del tipo de ubicacion de direccion (NOV-UB-16). LEFT JOIN:
  -- un tipo sin fila (JUD, DIR) sale NULL y no pierde la ubicacion.
  LEFT JOIN bdm_datos.catalogo_hom_tipoubic_dir htu
         ON htu.valor_fuente = e6.descripcion_tipo_ubicacion_dir
  LEFT JOIN bdm_tempo.stg_nov_flag_op_ubica f
         ON f.cod_dw_persona_ubic = e6.cod_dw_persona_ubic_dir
  -- La etiqueta I/A por la llave propia: ver la nota del flag_op.
  LEFT JOIN bdm_datos.mat_info_ubicacion mi
         ON mi.id = e6.cod_dw_persona_ubic
  -- Fase 1: misma correccion que el anti-join de la etapa 1, y aqui el efecto
  -- es visible en el dato: este MAX(bloqueado) alimenta FLAG_OP = 'E'
  -- (la unica via de BAJA del legado) y contra la vista ya solo podia dar 0.
  -- EXISTS contra la tabla de bloqueadas, que es lo que el MAX queria decir:
  -- "este id tiene alguna fila bloqueada".
  LEFT JOIN ( SELECT cod_dw_persona_ubic, CAST(1 AS INTEGER) AS bloqueado
                FROM bdm_tempo.stg_ubic_bloqueada ) b
         ON b.cod_dw_persona_ubic = e6.cod_dw_persona_ubic;

  -- ------------------------------------------------------------
  -- Pasos 23 y 24 del legado: las dos agregaciones y la etapa 2.
  -- Novedad.sql:8497-8530, :8571 y :8624-8671.
  --
  -- TRAMPA DEL LEGADO QUE SE PORTA LITERAL. La etapa 9 escribe '' para ciudad
  -- y departamento y '-1' para el DANE; las dos agregaciones escriben 'SV'
  -- para los tres (Novedad.sql:8502-8504). La etapa 2 une por igualdad en
  -- esas tres columnas (:8649-8651). En el legado no rompe porque la etapa 9
  -- ya aplico el COALESCE y nunca llega un NULL; aqui tampoco desde el
  -- 2026-10-21 (D-NOV-05), que la etapa 9 escribe el mismo ''.
  --
  -- DIVERGENCIA 5. El legado separa el primer reporte del ultimo con
  -- ID_FLAG_DESDE (Novedad.sql:8636-8637). Nuestra vista de reportes no trae
  -- esa bandera, de modo que se usan MIN y MAX de fecha_reporte, que es lo
  -- que la bandera marca.
  --
  -- Y LA FUENTE (T5, D-NOV-03, 2026-10-21). El legado escribe
  --   COALESCE(COALESCE(VFT.DESCRIPCION_FUENTE,'CAM'), h2.Descripcion_Hom...)
  -- (Novedad.sql:8635). El COALESCE interno nunca devuelve NULL, de modo que
  -- la homologacion a Linea JAMAS se aplica -- eso sigue siendo codigo muerto
  -- y no se porta --, PERO la fuente no sale siempre 'CAM': sale de V_FUENTE
  -- y 'CAM' solo cuando no hay coincidencia.
  --
  -- NO TENEMOS V_FUENTE NI cod_dw_fuente, asi que la fuente se deriva del
  -- typeOfData en v_xpm_reporte_relacion_persona_ubica: los tipos de
  -- suscriptor (1, 2, 3 y 17) dan 'SUS' y el resto 'CAM'. Decision del
  -- usuario del 2026-10-21. Es divergencia de ORIGEN, no de valor.
  --
  -- Y ESO DEVUELVE EL GRANO DEL LEGADO, que es lo que de verdad estaba mal.
  -- El GROUP BY de abajo incluye la fuente en la posicion 11, igual que
  -- Novedad.sql:8670: con un literal constante el grano colapsaba a una fila
  -- por RPU, y ahora es UNA FILA POR RPU Y FUENTE.
  --
  -- cod_dw_fuente sigue en NULL: es el codigo de la fuente en el catalogo del
  -- legado y no tiene equivalente en el datashare. No se inventa.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_agr;
  CREATE TABLE bdm_tempo.stg_nov_ubica_agr
  DISTSTYLE KEY DISTKEY(id_buro_persona)
  AS
  SELECT e9.info_basica                        AS id_buro_persona,
         e9.cod_pin_persona,
         e9.dato,
         COALESCE(e9.ciudad,       'SV')       AS ciudad,
         COALESCE(e9.departamento, 'SV')       AS departamento,
         COALESCE(e9.codigo_dane,  'SV')       AS codigo_dane,
         COUNT(DISTINCT r.id_buro_suscriptor)  AS numero_entidades,
         COUNT(*)                              AS numero_reportes
  FROM   bdm_tempo.stg_nov_ubica_etapa_9 e9
  -- SLCOPRBA-1450 (tanda B): LOS REPORTES SE UNEN POR LA LLAVE DE LA
  -- DIRECCION, NO POR e9.id. Desde que los canales entran como filas, el id
  -- de un telefono es cod_dw_contacto_propio y
  -- v_xpm_reporte_relacion_persona_ubica esta al grano de la direccion: con
  -- el id propio el INNER JOIN se llevaria TODAS las filas de canal y la
  -- etapa 2 saldria solo con direcciones -- en silencio, porque la etapa 9
  -- ya emite sus cinco columnas como literales por esta ruta
  -- (Novedad.sql:8358-8363). El mapa sale de stg_nov_ubica_e6, que esta vivo
  -- hasta la limpieza del final y tiene una fila por e9.id.
  -- Para una DIRECCION las dos llaves son la misma, de modo que esto no
  -- cambia nada de lo que ya estaba certificado.
  INNER JOIN bdm_tempo.stg_nov_ubica_e6 m
         ON m.cod_dw_persona_ubic = e9.id
  INNER JOIN bdm_tempo.v_xpm_reporte_relacion_persona_ubica r
         ON r.cod_dw_persona_ubic = m.cod_dw_persona_ubic_dir
  GROUP BY 1, 2, 3, 4, 5, 6;

  TRUNCATE TABLE bdm_tempo.stg_nov_ubica_etapa_2;

  INSERT INTO bdm_tempo.stg_nov_ubica_etapa_2 (
    tipo_identificacion, numero_identificacion, info_basica, cod_pin_persona,
    dato, cod_dw_fuente, id, ciudad, departamento, codigo_dane, fuente,
    reportado_desde, ultimo_reporte, numero_entidades, numero_reportes
  )
  SELECT e9.tipo_identificacion,
         e9.numero_identificacion,
         e9.info_basica,
         e9.cod_pin_persona,
         e9.dato,
         CAST(NULL AS INTEGER)            AS cod_dw_fuente,  -- sin origen en la vista de reportes
         e9.id,
         e9.ciudad,
         e9.departamento,
         e9.codigo_dane,
         r.fuente                         AS fuente,         -- ver la nota de la fuente, arriba
         MIN(r.fecha_reporte)             AS reportado_desde,
         MAX(r.fecha_reporte)             AS ultimo_reporte,
         MAX(a.numero_entidades)          AS numero_entidades,
         MAX(a.numero_reportes)           AS numero_reportes
  FROM   bdm_tempo.stg_nov_ubica_etapa_9 e9
  -- SLCOPRBA-1450 (tanda B): la llave de la direccion, igual que en la
  -- agregacion de arriba. Ver la nota de ahi.
  INNER JOIN bdm_tempo.stg_nov_ubica_e6 m
         ON m.cod_dw_persona_ubic = e9.id
  INNER JOIN bdm_tempo.v_xpm_reporte_relacion_persona_ubica r
         ON r.cod_dw_persona_ubic = m.cod_dw_persona_ubic_dir
  LEFT JOIN bdm_tempo.stg_nov_ubica_agr a
         ON  a.id_buro_persona = e9.info_basica
         AND a.cod_pin_persona = e9.cod_pin_persona
         AND a.dato            = e9.dato
         AND a.ciudad          = e9.ciudad
         AND a.departamento    = e9.departamento
         AND a.codigo_dane     = e9.codigo_dane
  GROUP BY 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11;

  -- ------------------------------------------------------------
  -- Limpieza del staging intermedio. Las dos tablas de contrato NO se tocan:
  -- son la salida y las leen los otros procedimientos del dominio.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_flag_op_ubica;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e1_dir;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e1;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e3;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e4;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_e6;
  DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_agr;

END;
$$;
