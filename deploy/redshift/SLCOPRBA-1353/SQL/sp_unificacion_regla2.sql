-- Orquestador Regla 2
-- Escenario: CALL escenarios R2 en orden
-- Fuente: edf_views -> bdm_tempo.v_xpm_* | Salida: bdm_datos.unificacion_direccion
-- Generado: tools/gen_unificacion_sps_por_escenario.py

-- Firma Framework Batch (6 params VARCHAR): in_solicitud, in_nit_suscriptor,
-- in_path_archivo, in_nemotecnico, in_id_facturacion, in_fecha_ejecucion.
-- Los parametros no se usan en la logica de unificacion (procesa edf_views completo).
CREATE OR REPLACE PROCEDURE bdm_datos.sp_unificacion_regla2(
    in_solicitud       VARCHAR,
    in_nit_suscriptor  VARCHAR,
    in_path_archivo    VARCHAR,
    in_nemotecnico     VARCHAR,
    in_id_facturacion  VARCHAR,
    in_fecha_ejecucion VARCHAR
)
NONATOMIC
LANGUAGE plpgsql
AS $$
DECLARE
  -- (Tarea 6.1) El orquestador maestro re-emite en los slots 4/5/6 del
  -- Framework_Batch: in_nemotecnico=Modo_Corrida, in_id_facturacion=Lote_Corrida,
  -- in_fecha_ejecucion=Watermark (frontera inferior inclusiva de la ventana
  -- DELTA; NO es la Fecha_Proceso). Se derivan aqui y se propagan a
  -- preparar_insumo(p_modo, p_watermark) y a cada escenario(p_modo, p_lote);
  -- ningun escenario re-parsea el Framework_Batch.
  -- SLCOPRBA-1398: SE DECLARAN SIN VALOR Y SE ASIGNAN EN EL CUERPO.
  -- Antes se derivaban aqui mismo, en la zona de declaracion. Eso parece
  -- inocente y no lo es: un valor que no castea revienta ANTES de BEGIN, donde
  -- no entra un IF, ni un EXCEPTION, ni nada. Con el Framework Batch pasaba
  -- siempre -- el slot 6 trae 'YYMM' y no una fecha --, de modo que estos tres
  -- SP no podian correr bajo el orquestador, pasara lo que pasara.
  -- Comprobado en DEV: 'invalid input syntax for type date: "0826"' y '"2610"'.
  p_modo      VARCHAR(64);
  p_lote      INTEGER;
  p_watermark DATE;
  v_aux       VARCHAR(32);
BEGIN

  -- El slot 4 trae el MNEMOTECNICO, no el modo
  -- (tf_fw_dynbtch, step_function_definition_builder.py:93).
  p_modo := NULLIF(bdm_datos.fw_resolver_param('MODO', in_nemotecnico), '');
  IF p_modo IS NULL THEN
    p_modo := 'FULL';   -- FULL por defecto (no romper lo desplegado, Req 10.1).
  END IF;

  p_lote := CAST(NULLIF(bdm_datos.fw_resolver_param('LOTE', in_id_facturacion), '') AS INTEGER);

  -- El slot 6 trae 'YYMM'. Aqui es el WATERMARK, no la Fecha_Proceso (ver la
  -- cabecera): NULL es legitimo y significa que no hay frontera inferior.
  v_aux := NULLIF(bdm_datos.fw_resolver_param('FECHA', in_fecha_ejecucion), '');
  p_watermark := CAST(v_aux AS DATE);

  CALL bdm_datos.sp_unificacion_r2_preparar_insumo(p_modo, p_watermark);
  -- El diccionario se reconstruye DESPUES del insumo y ANTES de esc4: esc4 y
  -- esc6 consumen su frecuencia y el motor consume nomen/valor.
  CALL bdm_datos.sp_unificacion_r2_construir_diccionario_complementos(p_modo, p_lote);
  CALL bdm_datos.sp_unificacion_r2_esc1_complemento_vacio_esc2_substring_complemento(p_modo, p_lote);
  -- Orden del legado: cada etapa marca sus filas en stg_regla2_e2 para que
  -- las POSTERIORES no las vuelvan a procesar.
  --   esc1/esc2 -> esc3 'L3' -> motor NIT 'X4' -> esc4 'B5'
  --             -> motor NIVEL 'A6' -> motor DIF 'D9' -> esc5 'C7'
  --             -> motor CRUCE 'A8' -> esc6 'E6'
  -- Los sitios que crean direcciones (PRO_UnificacionR2.sql:1602, :3423,
  -- :4016 y :4715) van INTERCALADOS, no al final: por eso el motor son cuatro
  -- llamadas y no una.
  CALL bdm_datos.sp_unificacion_r2_esc3_sin_nit_misma_nomenclatura(p_modo, p_lote);
  CALL bdm_datos.sp_unificacion_r2_motor_nit_empates_nuevas_direcciones(p_modo, p_lote);
  CALL bdm_datos.sp_unificacion_r2_esc4_diccionario_frecuencia_complemento(p_modo, p_lote);
  -- SITIO 2 ('A6', etapa 5.1 del legado, PRO_UnificacionR2.sql:2250-3607).
  -- Va AQUI, entre esc4 y esc5, que es donde el legado lo intercala. Su
  -- poblacion (Tmp_Unificacion_E051_C) y la de esc5 (Tmp_Unificacion_E05_C)
  -- son los dos subcasos del escenario 5 y difieren en UN predicado: el sitio
  -- 2 toma los pares cuyos VALORES difieren y esc5 aquellos cuyos valores son
  -- iguales. No hay starvation entre ellos.
  CALL bdm_datos.sp_unificacion_r2_motor_nivel_nueva_direccion(p_modo, p_lote);
  -- SITIO 4 ('D9', etapa 6.2 del legado, PRO_UnificacionR2.sql:4715-5448).
  -- El ultimo de los cuatro sitios que crean direcciones, y el que cierra
  -- R2-07. Toma los pares donde NINGUNA nomenclatura coincide en ninguna
  -- combinacion y los niveles difieren.
  --
  -- POR QUE VA ANTES DE esc5 Y NO DESPUES (divergencia de ORDEN, para GOB-03).
  -- En el legado esta etapa corre despues de esc5, y puede permitirselo porque
  -- el esc5 del legado es ESTRECHO: Tmp_Unificacion_E05_C (linea 3844) exige
  -- que una nomenclatura coincida EN LA MISMA POSICION y que las colas SE
  -- CONTENGAN, de modo que deja pasar intactos justo los pares que 'D9' recoge.
  -- Nuestro esc5 es MAS ANCHO -- le basta con que las dos nomenclaturas
  -- iniciales existan, difieran y esten a distinto nivel -- y por tanto todo
  -- par de 'D9' es tambien un par suyo. Colocado despues, este SP correria
  -- siempre contra cero filas.
  -- Se porta el REPARTO del legado y no el orden de sus lineas. El orden
  -- respecto del sitio 3 ('A8', etapa 6.1) es indiferente: los dos subcasos son
  -- disjuntos por construccion, porque el cruzado cumple
  -- A.NOMENCLATURA = B.NOMENCLATURA1 y eso es exactamente lo que la tercera
  -- condicion de 'D9' excluye. El sello lo fija el legado en la linea 5415.
  CALL bdm_datos.sp_unificacion_r2_motor_dif_nueva_direccion(p_modo, p_lote);
  CALL bdm_datos.sp_unificacion_r2_esc5_nomenclatura_menor_nivel_pierde(p_modo, p_lote);
  -- SITIO 3 ('A8', etapa 6.1 del legado, PRO_UnificacionR2.sql:4016-4708).
  -- El tercero de los cuatro sitios que crean direcciones, y el primero de los
  -- dos que faltaban para R2-07. Entra AQUI, entre esc5 y esc6, que es su
  -- posicion en el legado: esc5 subcaso 2 cierra en la linea 4011 y esc6
  -- subcaso 1 abre en la 4016.
  --
  -- Su poblacion es DISJUNTA de todo lo anterior: exige que una nomenclatura
  -- coincida en POSICION CRUZADA -- la que encabeza en un complemento va en
  -- medio en el otro -- y que las colas se contengan. El sitio 2 ('A6') y esc5
  -- ('C7') exigen coincidencia en la MISMA posicion, de modo que ningun par
  -- puede entrar a los dos. El sello 'A8' lo fija el legado en la linea 4672.
  CALL bdm_datos.sp_unificacion_r2_motor_cruce_nueva_direccion(p_modo, p_lote);
  CALL bdm_datos.sp_unificacion_r2_esc6_frecuencia_complemento_gana(p_modo, p_lote);

  -- ------------------------------------------------------------------
  -- CENSO DE ESCENARIOS (SLCOPRBA-1355)
  --
  -- Antes de dropear el staging, deja constancia de cuantas direcciones
  -- resolvio CADA escenario y cuantas no resolvio ninguno. El sello N_ID vive
  -- solo aqui; la tabla final guarda el par (direccion, padre) y no el motivo.
  --
  -- El catalogo de sellos va EXPLICITO y se cruza con LEFT JOIN a proposito:
  -- un sello que no produjo nada en la corrida aparece con 0 en vez de
  -- faltar. "Falta la fila" y "midio cero" no son lo mismo para quien lee el
  -- censo, y la diferencia importa: lo que no se ejecuta no da error, da cero
  -- en silencio.
  -- ------------------------------------------------------------------
  -- Fase 4: EL CENSO SUMA LO PODADO, y por eso hay un GROUP BY de mas.
  -- sp_unificacion_r2_preparar_insumo saca del insumo a las personas con UNA
  -- sola fila, que no pueden emparejarse en ninguna etapa. Esas filas ya no
  -- llegan a stg_regla2_e2, de modo que sin esto el cubo SIN_PAREJA caeria y
  -- perderiamos justo la medida que prueba que el port no tiene hueco.
  -- Las dos poblaciones son DISJUNTAS -- una persona podada no esta en e2 --,
  -- asi que SUM(personas) es exacto y no un COUNT(DISTINCT) aproximado.
  -- Y la clasificacion no admite duda: una persona con una sola fila tiene un
  -- grupo de un complemento, que es la definicion de SIN_PAREJA.
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_censo;
  CREATE TABLE bdm_tempo.stg_regla2_censo
  DISTSTYLE ALL
  AS
  SELECT z.bucket,
         SUM(z.direcciones) AS direcciones,
         SUM(z.personas)    AS personas
  FROM (
  SELECT b.bucket,
         COUNT(*)                          AS direcciones,
         COUNT(DISTINCT b.id_buro_persona) AS personas
  FROM (
    SELECT
      e.id_buro_persona,
      CASE
        WHEN e.n_id IS NOT NULL THEN e.n_id
        -- SLCOPRBA-1355: el PADRE de una unificacion no es una brecha.
        -- Cada escenario (salvo el motor) sella SOLO a la hija: el UPDATE
        -- matchea cod_dw_persona_ubic contra la tabla persist, que lleva las
        -- hijas. El padre se queda sin sello. Sin esta rama caia en
        -- SIN_RESOLVER, y en la primera corrida del censo (job #310) eso
        -- inflo la brecha de ~6000 a 31000: 25000 de esas filas eran los
        -- padres de las 25000 unificaciones que SI ocurrieron
        -- (H1 5000 + K2/L3/B5/C7/E6 4000 cada uno).
        -- El motor no sufre el problema porque marca el grupo COMPLETO, y por
        -- eso X4 da ~3 direcciones por persona.
        WHEN pad.id_padre IS NOT NULL THEN 'PADRE'
        -- "tenia pareja posible" = en su grupo hay al menos DOS complementos
        -- distintos, que es lo que todos los escenarios exigen para emparejar.
        -- Un grupo de un solo complemento no es una brecha: no hay con que
        -- unificar.
        --
        -- MIN/MAX de ventana y no COUNT(DISTINCT): Redshift no admite
        -- COUNT(DISTINCT) como funcion de ventana. Ademas PARTITION BY trata
        -- los NULL como iguales, que es lo que hace falta cuando
        -- texto_ubicacion llega nulo -- un JOIN los perderia.
        --
        -- Y LA VENTANA MIDE SOLO LAS FILAS QUE QUEDARON SIN RESOLVER, que es
        -- lo que el CASE de dentro consigue (SLCOPRBA-1355, medido en QA el
        -- 2026-10-30). Sin el, un grupo de TRES -- A y B con el MISMO
        -- complemento, C vacia -- que esc1 ya resolvio (C -> A) dejaba a B
        -- clasificada SIN_RESOLVER sin que nada hubiera fallado: C sale por su
        -- sello, A por la rama PADRE de arriba, y B no es ninguna de las dos.
        -- Medido: de los 35 grupos que QA daba como brecha, los 35 estaban ya
        -- unificados. Es el HERMANO del defecto del job #310 que esa misma
        -- rama PADRE vino a arreglar, un escalon mas abajo.
        --
        -- No vale la version burda -- "si el grupo tuvo alguna unificacion,
        -- nada en el es brecha" --: esconderia un par genuinamente sin
        -- resolver dentro de un grupo donde otro par si se unio.
        -- MIN/MAX ignoran los NULL, de modo que el CASE acota la ventana sin
        -- necesitar un segundo paso.
        WHEN MIN(CASE WHEN e.n_id IS NULL AND pad.id_padre IS NULL
                      THEN COALESCE(e.complemento, '') END) OVER (
               PARTITION BY e.id_buro_persona, e.texto_ubicacion,
                            e.cod_dw_tipo_ubicacion_dir, e.cod_dw_municipio)
          <> MAX(CASE WHEN e.n_id IS NULL AND pad.id_padre IS NULL
                      THEN COALESCE(e.complemento, '') END) OVER (
               PARTITION BY e.id_buro_persona, e.texto_ubicacion,
                            e.cod_dw_tipo_ubicacion_dir, e.cod_dw_municipio)
        THEN 'SIN_RESOLVER'
        ELSE 'SIN_PAREJA'
      END AS bucket
    FROM bdm_tempo.stg_regla2_e2 e
    LEFT JOIN ( SELECT DISTINCT id_padre
                  FROM bdm_tempo.stg_regla2_e2
                 WHERE id_padre IS NOT NULL ) pad
      ON pad.id_padre = e.cod_dw_persona_ubic
  ) b
  GROUP BY 1
  UNION ALL
  SELECT CAST('SIN_PAREJA' AS VARCHAR(20)) AS bucket,
         p.direcciones,
         p.personas
  FROM   bdm_tempo.stg_regla2_poda p
  WHERE  p.direcciones > 0
  ) z
  GROUP BY 1;

  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_poda;

  INSERT INTO bdm_datos.unif_escenario_censo
    (lote, modo, n_id, escenario, ref_legado, direcciones, personas, fecha_hora, usuario_bd)
  SELECT
    p_lote, p_modo, c.n_id, c.escenario, c.ref_legado,
    COALESCE(r.direcciones, 0), COALESCE(r.personas, 0),
    CURRENT_TIMESTAMP, CURRENT_USER
  FROM (
    SELECT 'H1'           AS bucket, CAST('H1' AS VARCHAR(10)) AS n_id,
           CAST('esc1 - complemento vacio'                        AS VARCHAR(120)) AS escenario,
           CAST('PRO_UnificacionR2.sql linea 201'                 AS VARCHAR(80))  AS ref_legado UNION ALL
    SELECT 'K2', 'K2', 'esc2 - complemento substring de otro',
                       'PRO_UnificacionR2.sql linea 388'                    UNION ALL
    SELECT 'L3', 'L3', 'esc3 - sin NIT, misma nomenclatura',
                       'PRO_UnificacionR2.sql linea 1729'                   UNION ALL
    SELECT 'X4', 'X4', 'motor sitio 1 - direccion nueva fusionada',
                       'PRO_UnificacionR2.sql linea 1705'                   UNION ALL
    SELECT 'B5', 'B5', 'esc4 - mayor frecuencia en el diccionario',
                       'PRO_UnificacionR2.sql linea 2226'                   UNION ALL
    SELECT 'C7', 'C7', 'esc5 - gana la nomenclatura de menor nivel',
                       'PRO_UnificacionR2.sql linea 3991'                   UNION ALL
    SELECT 'E6', 'E6', 'esc6 - mayor frecuencia del complemento gana',
                       'sello AGREGADO: el legado no marca esc6'            UNION ALL
    SELECT 'A6', 'A6', 'sitio 2 (etapa 5.1) - direccion nueva por nivel distinto',
                       'PRO_UnificacionR2.sql linea 3423'                   UNION ALL
    SELECT 'A8', 'A8', 'sitio 3 (etapa 6.1) - direccion nueva por nomenclatura cruzada',
                       'PRO_UnificacionR2.sql linea 4016'                   UNION ALL
    SELECT 'D9', 'D9', 'sitio 4 (etapa 6.2) - direccion nueva, ninguna nomenclatura coincide',
                       'PRO_UnificacionR2.sql linea 4715'                   UNION ALL
    SELECT 'PADRE', NULL, 'PADRE de una unificacion de esta corrida (no es brecha)',
                       'ninguno: el escenario sella solo a la hija'         UNION ALL
    SELECT 'SIN_RESOLVER', NULL, 'sin resolver, tenia pareja posible <- BRECHA',
                       'ninguno: es lo que el port no cubre'                UNION ALL
    SELECT 'SIN_PAREJA',   NULL, 'sin pareja posible (un solo complemento en el grupo)',
                       'ninguno: no es brecha, no hay con que unificar'
  ) c
  LEFT JOIN bdm_tempo.stg_regla2_censo r
    ON r.bucket = c.bucket;

  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_censo;

  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_insumo;
  -- Fase 4: las dos de la poda. stg_regla2_poda ya se borra tras el censo;
  -- aqui se repite por si el censo no llego a correr.
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_insumo_base;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_poda;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_esc1_pares;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e1;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_esc2_pares;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e2;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e03;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e03_a;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e03_e1;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e04;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e04_a;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e04_c1;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e04_ganador;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e04_e;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e05;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e05_a;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e05_pares;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e06_freq;
  DROP TABLE IF EXISTS bdm_tempo.stg_regla2_e06_pares;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_cand;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_mdir;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_base;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_grupo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_pares;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_componentes;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_nueva_nomen;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_fusion;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_insumo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_miembros;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_nit_persist;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_base;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_cand;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_mdir;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_grupo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_pares;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_componentes;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_nueva_nomen;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_fusion;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_insumo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_miembros;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_niv_persist;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_base;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_cruce;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_cand;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_grupo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_fusion;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_componentes;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_nueva_nomen;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_cabeza;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_insumo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_miembros;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_crz_persist;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_base;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_cand;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_conteo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_orden;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_fusion;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_componentes;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_nueva_nomen;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_cabeza;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_insumo;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_miembros;
  DROP TABLE IF EXISTS bdm_tempo.stg_motor_dif_persist;

EXCEPTION WHEN OTHERS THEN
  RAISE EXCEPTION 'sp_unificacion_regla2 failed: %', SQLERRM;
END;
$$;
-- SLCOPRBA-1355: re-DPLY DEV post DROP SCHEMA strct #256
