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
  --     sp_novedades_ubicacion_edf.sql:138-143 (anti-join) y :441-444
  --     (MAX(bloqueado) para flag_op = 'E'); en este espejo son
  --     sp_novedades_ubicacion_mock.sql:116-121 y :419-422. Las citas del
  --     real estaban corridas una linea; medidas el 2026-12-02.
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
  --     MEDIDO UNO A UNO el 2026-12-02, que es lo que esta nota pedia: de 22
  --     usos de la vista, solo CINCO son el conteo puro -- R1 y R2 en las dos
  --     vias, y el stg_cert_ent del evaluador mock. Los otros 17 NO se tocan:
  --     R3 necesita ademas MAX(fecha_reporte) y usa el JOIN como
  --     multiplicador de frecuencia en dos diccionarios; el preparar del
  --     Ordenamiento la copia a grano de FILA con cod_suscriptor;
  --     actividad_economica solo quiere MAX(fecha_reporte);
  --     contactabilidad la ordena por fecha en una ventana; y las dos
  --     agregaciones de la etapa 9 de Novedades agrupan por otra llave y
  --     piden COUNT(*) y la fuente.
  --     El evaluador mock se deja leyendo la vista A PROPOSITO: una medida de
  --     observabilidad no debe leer la misma tabla de staging que verifica, y
  --     el reset la trunca.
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
  -- (4b) PROYECCION MINIMA DE LA UBICACION ESTANDARIZADA -- Fase 3.
  --     v_mock_ubicacion_estandarizada lleva DOS funciones de ventana particionadas por
  --     cod_dw_ubic sobre la base ENTERA (cd0.* son 30 columnas, mas
  --     ROW_NUMBER y MAX(score)), y la base esta distribuida por
  --     id_buro_persona: la ventana REDISTRIBUYE las 1.410.450.307 filas
  --     medidas en PDN el 2026-12-01. Hasta hoy eso ocurria DENTRO de la
  --     sentencia de la R1 y otra vez dentro de la de la R2, en el mismo
  --     segmento que los otros cinco joins -- el segmento 27, 16,85 h de las
  --     17,6 y 120 GB a disco. Aqui se paga UNA vez por lote, y en TRES
  --     columnas en vez de quince: las unicas que R1 y R2 le piden.
  --     ES VALIDO FOTOGRAFIARLA AL ABRIR EL LOTE, y la razon es verificable,
  --     no una suposicion: la vista lee solo stg_mock_base_contacto y
  --     bdm_datos.geo_atributos_mock, sin UNION con ninguna tabla que la corrida
  --     escriba. Lo que SI cambia durante la corrida es geo_atributos_mock, que el
  --     cargador GEO llena antes de la Regla 3 -- POR ESO LA R3 SIGUE
  --     LEYENDO LA VISTA y no esta tabla: el reenganche necesita las
  --     coordenadas frescas, y R1 y R2 no leen coordenadas.
  --     Una fila por cod_dw_ubic: la vista ya trae WHERE rn_ubic = 1, de modo
  --     que el INNER JOIN de los dos insumos no cambia de cardinalidad.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_mock_unif_ubic;
  CREATE TABLE bdm_tempo.stg_mock_unif_ubic
  DISTSTYLE KEY DISTKEY (cod_dw_ubic)
  SORTKEY (cod_dw_ubic)
  AS
  SELECT cod_dw_ubic,
         texto_ubicacion,
         cod_dw_ciudad
    FROM bdm_tempo.v_mock_ubicacion_estandarizada;

  -- ------------------------------------------------------------
  -- (4c) PROYECCION MINIMA DE LA DIRECCION FISICA -- Fase 3.
  --     v_mock_direccion_fisica hace SELECT DISTINCT de OCHO columnas sobre la base
  --     entera, que es otra redistribucion completa, y tambien ocurria dentro
  --     de la sentencia de la R1 y dentro de la de la R2. Las dos le piden
  --     UNA columna: el complemento.
  --     EL DISTINCT A DOS COLUMNAS NO CAMBIA EL RESULTADO, y la razon es que
  --     los dos insumos terminan en un GROUP BY sobre todas sus columnas
  --     proyectadas: una fila de mas por (llave, complemento) se colapsaba
  --     alli igual. Lo que se gana es que el LEFT JOIN deja de multiplicar.
  --     LA FOTO ES VALIDA Y LA CONDICION ES ESTA: la vista une la base con
  --     bdm_datos.direccion_fisica_generada_mock, que escriben los CUATRO motores de la
  --     Regla 2, y los cuatro corren DESPUES de que esta tabla y los dos
  --     insumos esten construidos. La Regla 1 no crea direcciones.
  --     SI ALGUN DIA LA R1 CREA UNA DIRECCION, ESTA FOTO QUEDA OBSOLETA EN
  --     SILENCIO y hay que mover los pasos 4b y 4c a cada regla. Es la misma
  --     clase de defecto que la regresion de los predicados de bloqueo de la
  --     Fase 1: no pierde una fila ni levanta un error.
  -- ------------------------------------------------------------
  DROP TABLE IF EXISTS bdm_tempo.stg_mock_unif_dirf;
  CREATE TABLE bdm_tempo.stg_mock_unif_dirf
  DISTSTYLE KEY DISTKEY (cod_dw_direccion_fisica)
  SORTKEY (cod_dw_direccion_fisica)
  AS
  SELECT DISTINCT
         cod_dw_direccion_fisica,
         complemento
    FROM bdm_tempo.v_mock_direccion_fisica;

  -- ------------------------------------------------------------
  -- (5) Guarda. Una base vacia NO se puede dejar pasar: las vistas seguirian
  --     respondiendo, la cadena entera correria sobre cero filas y NADA
  --     fallaria. Es el patron que esta bitacora ya pago con GEO -- un fallo
  --     que no tumba el build es peor que uno que si.
  -- ------------------------------------------------------------
  SELECT COUNT(*) INTO v_filas FROM bdm_tempo.stg_mock_base_contacto;
  SELECT COUNT(*) INTO v_bloq  FROM bdm_tempo.stg_mock_ubic_bloqueada;
  SELECT COUNT(*) INTO v_rep   FROM bdm_tempo.stg_mock_reporte_conteo;

  -- DOS CEROS DISTINTOS, Y CONFUNDIRLOS CUESTA EL BANCO O UN FALLO MUDO:
  --
  --   base = 0 y bloqueadas > 0  ->  LA FUENTE TENIA DATO Y EL FILTRO SE LO
  --     LLEVO ENTERO. Eso es un defecto nuestro y se aborta: dejarlo pasar es
  --     la cadena completa sobre cero filas sin que nada falle, que es el
  --     patron que esta bitacora ya pago con GEO.
  --
  --   base = 0 y bloqueadas = 0  ->  LA FUENTE ESTA VACIA. No hay nada que
  --     filtrar y no hay defecto que reportar. Es el caso del banco, donde el
  --     stub del datashare tiene CERO filas en xpm, xpm_location y
  --     xpm_location_val_contactinformations -- medido el 2026-12-02 --, de
  --     modo que la cadena real del banco nunca ha procesado un dato: solo
  --     prueba que el SQL ejecuta. Abortar aqui dejaria 'fase dt' en rojo
  --     para siempre y con ella la unica prueba del doble DPLY.
  --
  -- NO SE CUENTA LA FUENTE PARA DISTINGUIRLOS: un COUNT(*) sobre
  -- v_mock_contacto_direccion son 1.686.291.633 filas en PDN, o sea pagar otra
  -- vez justo lo que esta Fase quita. Las bloqueadas ya estan contadas.
  IF v_filas = 0 AND v_bloq > 0 THEN
    RAISE EXCEPTION 'sp_preparar_base_contacto_mock: stg_base_contacto quedo en CERO filas para el lote % con % bloqueadas en la fuente: el filtro se llevo el universo entero. Se aborta.', p_lote, v_bloq;
  END IF;

  IF v_filas = 0 THEN
    -- Queda en la traza igual: el control guarda filas = 0, que es lo que
    -- contesta la unica pregunta que el verde no contesta -- hizo algo?
    RAISE WARNING 'sp_preparar_base_contacto_mock: la fuente esta VACIA para el lote % (base 0, bloqueadas 0). La cadena correra sobre cero filas.', p_lote;
  END IF;

  ANALYZE bdm_tempo.stg_mock_base_contacto;
  ANALYZE bdm_tempo.stg_mock_ubic_bloqueada;
  ANALYZE bdm_tempo.stg_mock_reporte_conteo;
  ANALYZE bdm_tempo.stg_mock_unif_ubic;
  ANALYZE bdm_tempo.stg_mock_unif_dirf;

  INSERT INTO bdm_tempo.stg_mock_base_contacto_ctl
    (lote, filas, bloqueadas, reportes, fecha_hora, usuario_bd)
  VALUES
    (p_lote, v_filas, v_bloq, v_rep, GETDATE(), CURRENT_USER);

  RAISE INFO 'sp_preparar_base_contacto_mock: lote % -- base % filas, bloqueadas %, reportes %.', p_lote, v_filas, v_bloq, v_rep;

END;
$$;
