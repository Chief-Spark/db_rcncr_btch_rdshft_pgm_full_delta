-- Novedades - carga de la tabla final del dominio UBICACION
-- Port de lo que en el legado hacen los dos TPT, no un SP:
--   P0035_Extractor_Novedades_120.TPT:86-176  vista Vstg_Reconocer_Info_Ubica
--   P0035_Extractor_Novedades_130.TPT:215     filtro Severidad <> -1
--   P0035_Extractor_Novedades_130.TPT:573-703 UPSERT y DELETE por ID
-- Fuente: bdm_tempo.stg_nov_ubica_etapa_9 | Salida: bdm_datos.mat_info_ubicacion
--
-- QUE ES SEVERIDAD Y POR QUE AQUI NO HACE FALTA CALCULARLA.
--   En el legado la vista de staging compara cada fila contra la tabla viva
--   por LEFT JOIN (120.TPT:174-175) y emite 1 para alta o cambio, 2 para
--   baja y -1 para "sin cambio"; el TPT descarta los -1. Nuestra etapa 9 ya
--   trae flag_op con esa misma informacion (I, A, E), calculada contra la
--   misma tabla viva, de modo que el filtro es flag_op IS NOT NULL.
--
-- LA FOTO MANDA: LO QUE NO VIENE EN LA ETAPA 9 SALE DE LA TABLA (PDN 22-dic).
--   La etapa 9 es la foto completa del universo en cada corrida, FULL o
--   DELTA: la ventana solo decide la etiqueta I/A. El legado vaciaba las
--   siete MAT antes de cargar (111.BTQ:817-836, DELETE ... ALL); el UPSERT
--   solo, sin ese vaciado, dejaba para siempre las filas cuyo id salio del
--   universo. En PDN eran 313 M filas de canal del FULL del 16-dic con ids
--   que no existian ya en ningun lado. Por eso el paso 0 borra los ids que
--   la etapa 9 de hoy no trae. Guarda: si la etapa 9 viene vacia no se
--   borra nada (una etapa vacia es un fallo, no un universo vacio).
--
-- UPSERT SIN MERGE: se borra la llave y se vuelve a insertar, dentro del
--   mismo procedimiento. Es el idioma que ya usa el resto de la cadena y no
--   depende de la version de Redshift. Los dos DELETE llevan WHERE explicito
--   [REDSHIFT:232].

CREATE OR REPLACE PROCEDURE bdm_datos.sp_novedades_cargar_mat_ubicacion_edf(
    p_lote INTEGER
)
NONATOMIC
LANGUAGE plpgsql
AS $$
DECLARE
  v_etapa9 BIGINT;
  v_fuera  BIGINT;
BEGIN

  -- 0) Salida del universo: ids de la tabla que la foto de hoy no trae.
  SELECT COUNT(*) INTO v_etapa9 FROM bdm_tempo.stg_nov_ubica_etapa_9;
  IF v_etapa9 > 0 THEN
    DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_fuera;
    CREATE TABLE bdm_tempo.stg_nov_ubica_fuera
    DISTSTYLE KEY DISTKEY (id)
    AS
    SELECT u.id
    FROM bdm_datos.mat_info_ubicacion u
    LEFT JOIN ( SELECT DISTINCT id FROM bdm_tempo.stg_nov_ubica_etapa_9 ) e
           ON e.id = u.id
    WHERE e.id IS NULL;

    SELECT COUNT(*) INTO v_fuera FROM bdm_tempo.stg_nov_ubica_fuera;
    RAISE INFO 'mat_info_ubicacion: % filas salen del universo', v_fuera;

    DELETE FROM bdm_datos.mat_info_ubicacion
    USING bdm_tempo.stg_nov_ubica_fuera f
    WHERE bdm_datos.mat_info_ubicacion.id = f.id;

    DROP TABLE IF EXISTS bdm_tempo.stg_nov_ubica_fuera;
  ELSE
    RAISE WARNING 'mat_info_ubicacion: etapa 9 vacia, no se purga';
  END IF;

  -- 1) Baja: la fila bloqueada desaparece de la tabla final (130.TPT:703).
  DELETE FROM bdm_datos.mat_info_ubicacion
  WHERE id IN ( SELECT id
                  FROM bdm_tempo.stg_nov_ubica_etapa_9
                 WHERE flag_op = 'E' );

  -- 2) Alta y cambio: se retira la version anterior de las llaves que vuelven
  --    a entrar, para que el INSERT siguiente no duplique.
  DELETE FROM bdm_datos.mat_info_ubicacion
  WHERE id IN ( SELECT id
                  FROM bdm_tempo.stg_nov_ubica_etapa_9
                 WHERE flag_op IN ('I', 'A') );

  INSERT INTO bdm_datos.mat_info_ubicacion (
    cod_tipo_ident_fte, tipo_identificacion, numero_identificacion, id, orden,
    indicativo, dato, estrato, tipo, zona, ciudad, departamento,
    longitud, latitud, reportado_desde, ultimo_reporte, fuente,
    numero_reportes, numero_entidades, barrio, localidad, codigo_postal,
    clase, info_basica, codigo_dane,
    es_tipo_crr, es_tipo_res, es_tipo_ppl, es_tipo_agn, es_tipo_suc,
    es_tipo_est, es_tipo_cdi, es_tipo_lab, tipo_cuenta,
    cod_dw_ubic, cod_dw_direccion_fisica, cod_dw_telefono,
    cod_dw_direccion_electronica, ind_unificacion, cod_dw_tipo_ubicacion_dir,
    cod_pin_persona, flag_op, lote, fecha_actualizacion, usuario_bd
  )
  SELECT
    cod_tipo_ident_fte, tipo_identificacion, numero_identificacion, id, orden,
    indicativo, dato, estrato, tipo, zona, ciudad, departamento,
    longitud, latitud, reportado_desde, ultimo_reporte, fuente,
    numero_reportes, numero_entidades, barrio, localidad, codigo_postal,
    clase, info_basica, codigo_dane,
    es_tipo_crr, es_tipo_res, es_tipo_ppl, es_tipo_agn, es_tipo_suc,
    es_tipo_est, es_tipo_cdi, es_tipo_lab, tipo_cuenta,
    cod_dw_ubic, cod_dw_direccion_fisica, cod_dw_telefono,
    cod_dw_direccion_electronica, ind_unificacion, cod_dw_tipo_ubicacion_dir,
    cod_pin_persona,
    -- El codigo numerico del legado (120.TPT:169-173): I -> 1, A -> 2, E -> 3.
    CASE WHEN flag_op = 'I' THEN 1
         WHEN flag_op = 'A' THEN 2
         WHEN flag_op = 'E' THEN 3 END,
    p_lote, GETDATE(), CURRENT_USER
  FROM bdm_tempo.stg_nov_ubica_etapa_9
  WHERE flag_op IN ('I', 'A');

END;
$$;
