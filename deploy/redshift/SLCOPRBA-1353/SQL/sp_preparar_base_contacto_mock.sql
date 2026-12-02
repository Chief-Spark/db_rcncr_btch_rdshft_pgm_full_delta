-- Fase 1 del incidente de PDN (query 2847210, 2026-12-01)
-- Materializa UNA vez por lote la base del datashare ya FILTRADA por bloqueo.
-- Fuente: bdm_tempo.v_mock_contacto_direccion | Salida: bdm_tempo.stg_mock_base_contacto
-- Prerequisito: vistas v_mock_* desplegadas (strct)
--
-- POR QUE EXISTE. Medido en PDN el 2026-12-01 sobre la query 2847210:
--   * v_xpm_contacto_direccion devuelve 1.686.291.633 filas;
--   * el segmento 27 del plan se llevo 60.652 s (16,85 h de las 17,6 h de la
--     consulta), derramando 120 GB a disco y leyendo 281 GB;
--   * el plan de sp_unificacion_r1_preparar_insumo relee la base CUATRO veces
--     y trae 29 DS_BCAST_INNER; el de la R2, 28.
-- La causa de que no se pueda podar antes es que 'bloqueado' NO es una
-- columna: es un CASE que depende del LEFT JOIN contra v_xpm_cuenta_bloqueada
-- (02_vistas_insumo_edf_views.sql:201-203, 235-241). El filtro
-- COALESCE(bloqueado,0)=0 no se puede empujar por debajo de ese join, de modo
-- que los 1.686 M pasan enteros y DESPUES se tiran tres de cada cuatro.
--
-- LAS TABLAS SE CREAN AQUI Y NO EN strct A PROPOSITO. El renderizador del
-- snapshot DDL topa en 1.200 celdas y strct va por 1.157: declarar aqui las 29
-- columnas lo dejaria en ~1.192, a una del borde que ya tumbo un despliegue en
-- verde (REDSHIFT:330). Las tablas creadas DENTRO de un cuerpo de
-- procedimiento no cuentan para el snapshot, que es lo que ya hacen los otros
-- 69 archivos de este paquete.
--
-- VA POR CTAS Y NO CON TIPOS DECLARADOS: los tipos los fija la vista. Declarar
-- 29 columnas a mano es la misma clase de error que inventarse un nombre de
-- columna en vez de abrir el DDL.
--
-- COSTE ASUMIDO: son DOS pasadas sobre la vista, una por tabla. Se paga una
-- vez por lote contra las ~65 referencias que hoy la derivan en cada corrida.
-- Si la medicion dice que esa segunda pasada pesa, el sitio de colapsarla es
-- este archivo.

CREATE OR REPLACE PROCEDURE bdm_datos.sp_preparar_base_contacto_mock(
    p_lote INTEGER   -- Lote_Corrida: la base se construye UNA vez por lote
)
NONATOMIC
LANGUAGE plpgsql
AS $$
DECLARE
  v_ya     INTEGER := 0;
  v_filas  BIGINT  := 0;
  v_bloq   BIGINT  := 0;
  v_rep    BIGINT  := 0;
BEGIN

  -- ------------------------------------------------------------
  -- (1) Control. Existe para que un Ordenamiento o un Novedades lanzados
  --     sueltos NO reconstruyan la base que la Unificacion acaba de dejar,
  --     y para que ninguno de los tres lea una foto de otro lote.
  -- ------------------------------------------------------------
  CREATE TABLE IF NOT EXISTS bdm_tempo.stg_mock_base_contacto_ctl (
    lote        INTEGER   NOT NULL,
    filas       BIGINT,
    bloqueadas  BIGINT,
    reportes    BIGINT,
    fecha_hora  TIMESTAMP NOT NULL,
    usuario_bd  VARCHAR(100)
  )
  DISTSTYLE ALL;

  SELECT COUNT(*) INTO v_ya
    FROM bdm_tempo.stg_mock_base_contacto_ctl
   WHERE lote = p_lote;

  IF v_ya > 0 THEN
    RAISE INFO 'sp_preparar_base_contacto_mock: base ya construida para el lote %. No se rehace.', p_lote;
    RETURN;
  END IF;

  -- ------------------------------------------------------------
  -- (2) La base, YA filtrada. DISTKEY por persona: es la llave por la que
  --     R1, R2 y el Ordenamiento agrupan y unen, de modo que sus joins pasan
  --     a estar colocados en vez de difundirse.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_mock_base_contacto;
  CREATE TABLE bdm_tempo.stg_mock_base_contacto
  DISTSTYLE KEY DISTKEY (id_buro_persona)
  SORTKEY (id_buro_persona, cod_dw_ubic)
  AS
  SELECT *
    FROM bdm_tempo.v_mock_contacto_direccion
   WHERE COALESCE(bloqueado, 0) = 0;

  -- ------------------------------------------------------------
  -- (3) Las bloqueadas, solo la llave. NO es un adorno: es lo unico que
  --     mantiene a Novedades con el mismo comportamiento, porque es el unico
  --     proceso que necesita SABER cuales estan bloqueadas --
  --     sp_novedades_ubicacion_edf.sql:137-140 (anti-join) y :441-443
  --     (MAX(bloqueado) para flag_op = 'E').
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_mock_ubic_bloqueada;
  CREATE TABLE bdm_tempo.stg_mock_ubic_bloqueada
  DISTSTYLE KEY DISTKEY (cod_dw_persona_ubic)
  SORTKEY (cod_dw_persona_ubic)
  AS
  SELECT DISTINCT cod_dw_persona_ubic
    FROM bdm_tempo.v_mock_contacto_direccion
   WHERE COALESCE(bloqueado, 0) = 1;

  -- ------------------------------------------------------------
  -- (4) El conteo de entidades reportantes, preagregado.
  --     Es la QUINTA relectura y la unica que no sale de contacto_direccion:
  --     v_xpm_reporte_relacion_persona_ubica arranca de xpm_counterparties,
  --     495.878.405 filas medidas en PDN, y la releen R1, R2, R3 y dos SP de
  --     Novedades.
  --     R1 (:49,:86) y R2 (:51,:92-93) solo le piden
  --     COUNT(DISTINCT id_buro_suscriptor) por ubicacion, de modo que el
  --     conteo se hace UNA vez aqui y alli queda un LEFT JOIN por columna.
  --     OJO: solo se sustituye donde el uso es EXACTAMENTE el conteo. R3 y
  --     los otros dos SP de Novedades hay que mirarlos uno a uno antes.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_mock_reporte_conteo;
  CREATE TABLE bdm_tempo.stg_mock_reporte_conteo
  DISTSTYLE KEY DISTKEY (cod_dw_persona_ubic)
  SORTKEY (cod_dw_persona_ubic)
  AS
  SELECT cod_dw_persona_ubic,
         COUNT(DISTINCT id_buro_suscriptor) AS numero_entidades_reportan
    FROM bdm_tempo.v_mock_reporte_relacion_persona_ubica
   GROUP BY 1;

  -- ------------------------------------------------------------
  -- (5) Guarda. Una base vacia NO se puede dejar pasar: las vistas seguirian
  --     respondiendo, la cadena entera correria sobre cero filas y NADA
  --     fallaria. Es el patron que esta bitacora ya pago con GEO -- un fallo
  --     que no tumba el build es peor que uno que si.
  -- ------------------------------------------------------------
  SELECT COUNT(*) INTO v_filas FROM bdm_tempo.stg_mock_base_contacto;
  SELECT COUNT(*) INTO v_bloq  FROM bdm_tempo.stg_mock_ubic_bloqueada;
  SELECT COUNT(*) INTO v_rep   FROM bdm_tempo.stg_mock_reporte_conteo;

  IF v_filas = 0 THEN
    RAISE EXCEPTION 'sp_preparar_base_contacto_mock: stg_base_contacto quedo en CERO filas para el lote %. Se aborta.', p_lote;
  END IF;

  ANALYZE bdm_tempo.stg_mock_base_contacto;
  ANALYZE bdm_tempo.stg_mock_ubic_bloqueada;
  ANALYZE bdm_tempo.stg_mock_reporte_conteo;

  INSERT INTO bdm_tempo.stg_mock_base_contacto_ctl
    (lote, filas, bloqueadas, reportes, fecha_hora, usuario_bd)
  VALUES
    (p_lote, v_filas, v_bloq, v_rep, GETDATE(), CURRENT_USER);

  RAISE INFO 'sp_preparar_base_contacto_mock: lote % -- base % filas, bloqueadas %, reportes %.', p_lote, v_filas, v_bloq, v_rep;

END;
$$;
