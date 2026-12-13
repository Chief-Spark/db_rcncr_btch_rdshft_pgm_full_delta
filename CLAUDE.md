# Reconocer - repo de PROGRAMAS (pgm)

Unificacion de direcciones y Ordenamiento (scoring de contactabilidad) de
Experian Reconocer, migrados de Teradata a Amazon Redshift.

Este repo tiene `global.type = program`: **solo procedimientos almacenados**.
Se despliega **despues de `strct` y antes de `dt`**.

## Donde esta que

| Pieza | Archivo |
|---|---|
| Orquestador de Unificacion | `16_sp_unificacion_ciclo.sql` (+ `16b` mock) |
| Regla 2, cascada completa | `sp_unificacion_regla2.sql` (+ mock) |
| Los cuatro sitios que crean direcciones | `sp_unificacion_r2_motor_{nit,nivel,cruce,dif}_*.sql` |
| Orquestador de Ordenamiento | `19_sp_ordenamiento_ciclo.sql`, `sp_ordenamiento_ejecucion_mock.sql` |
| Scoring por canal | `sp_ordenamiento_scoring_{dir,tel,cel,ema}_edf.sql` |
| Gate por arquetipo | `sp_unificacion_mock_gate_arq.sql` |
| Evaluador de criterios | `sp_cert_evaluar_criterios_mock.sql` |

## La cascada de la Regla 2 (el orden IMPORTA)

```
esc1/esc2 -> esc3 'L3' -> motor NIT 'X4' -> esc4 'B5' -> motor NIVEL 'A6'
          -> motor DIF 'D9' -> esc5 'C7' -> motor CRUCE 'A8' -> esc6 'E6'
```
Es *starvation by design*: cada etapa lee `ind_unificacion = 'N'` y sella lo que
resuelve. **Cambiar el orden cambia que se unifica con que.** `D9` corre antes
de `esc5` a proposito (divergencia documentada: nuestro `esc5` es mas ancho que
el del legado).

## Ordenamiento: los SP de scoring son compartidos

No hay espejo mock de `sp_ordenamiento_scoring_*_edf` ni de
`sp_ordenamiento_consolidacion_edf`: **el mock reutiliza los reales**. Lo unico
propio del mock es `sp_ordenamiento_preparar_insumos_mock`, que materializa las
MISMAS tablas `bdm_tempo.stg_*` cambiando solo las fuentes. Por eso una
correccion de scoring se hace **una vez** y vale para las dos vias.

## Fuentes de verdad del negocio

- Unificacion: `PRO_UnificacionR2.sql` (legado Teradata).

**EL LEGADO COMPLETO YA ESTA EN EL REPO (2026-10-20): `dt/docs/legado_teradata/`.**
Unificacion, Ordenamiento (`Caracteristicas.txt`, `Ordenamiento.sql`), Novedades
(`Novedad.sql` y los cuatro scripts P0035), GEO, catalogos y el Batch P0033.
`PRO_UnificacionR2` es `reconocer/unificacion/DB/Unificacion.sql:1740-7958`: las
citas `PRO_UnificacionR2.sql:N` de este repo son `Unificacion.sql:N+1739`.
**`Caracteristicas.txt` mezcla CR y LF**: hay dos numeraciones (261 lineas por LF,
3.170 por CR+LF) y este repo usa las dos con el mismo nombre. Toda cita nueva dice
cual usa. Hallazgos de la lectura completa y lo que desmiente de esta bitacora:
`dt/docs/ANALISIS_AS_IS_HOMOLOGACION.md`.
- Ordenamiento F4: **`Caracteristicas.txt`** (ese archivo *es* el modelo).
  F1-F3: `Prc_Ordenamiento2.sql`.

**EL LEGADO DE F1-F3 YA ESTA EN EL REPO Y ANTES NO LO ESTABA.** Vivia en un
directorio temporal de sesion y se perdia al cerrarla, de modo que el unico
modo de cumplir la regla 4 sobre esas tres fases era volver a pedirlo. Hoy son
18 archivos y 13.826 lineas en **`dt/docs/legado_ordenamiento_f1_f3/`**, con un
`README.md` que reparte los 17 SP por fase -- el reparto NO sale de los
encabezados, que solo repiten la firma, sino de la evidencia de cada criterio.

Tres cosas de ese README que ahorran el primer dia de lectura:

- **CUIDADO: HAY DOS COLUMNAS DE PORTAFOLIO Y SE CONFUNDEN CON FACILIDAD.**
  *(Esta vineta decia antes dos cosas y las dos eran falsas: que "el corazon de
  F2 son 20 lineas" y que "`F2-05` y el codigo no coinciden". Las dos salian de
  haber leido la columna equivocada.)*
  - `Portafolio_Nuevo` son **20 lineas** (`:376-389`) sobre el prefijo de dos
    digitos del `cod_suscriptor`, y decide el `Sector` (`:391-396`). **Ya esta
    portado**, en `sp_ordenamiento_preparar_insumos_edf` y con su catalogo en
    `23_ddl_catalogo_portafolio_ord.sql`. Produce ONCE valores.
  - `Portafolio`, que es el de **`F2-05`**, es otra cosa: un `CASE` anidado de
    **179 lineas** (`:304-375`) sobre **nueve** columnas -- tipo de cuenta,
    tipo de obligacion, tipo de relacion, clase de garantia, cuotas pactadas,
    `cod_suscriptor`, `cod_dw_cta` y las banderas `Flag_Comp_Cta_Activo` y
    `_Pasivo`. Produce **NUEVE** valores: `AH, CC, CO, CT, HP, IN, OT, RO, VE`.
- **`F2-05` y el codigo SI coinciden**: esos nueve son exactamente los que el
  criterio nombra. No hay divergencia que escribir.
- **Y la consecuencia de planificacion es la contraria de la que esta nota
  daba: F2 es la MAS cara de las tres fases**, no la mas barata. No porque
  falte dato -- en mock se siembra -- sino porque el clasificador es grande y
  de sus nueve columnas hoy solo existe `cod_suscriptor`.
- **Los dos predicados de exclusion de F3 estan en el orquestador, no en los
  SP** (`Prc_Ordenamiento2.sql:1122-1126`), y el de bloqueo es un **anti-join**
  que excluye el id entero, no la fila. Es la misma distincion que ya costo una
  divergencia en Novedades.

Y la consecuencia que importa para planificar: **el mock de F1-F3 no necesita
el datashare.** `docs/PETICION_DATASHARE_F1_F3_ORDENAMIENTO.md` pide once
objetos BTT y diez REC, y por eso estas fases llevan paradas desde el
principio; esa peticion es para la via REAL. En mock las fuentes las sembramos
nosotros, igual que las seis tablas que ya alimentan Unificacion y F4.

## Reglas que no se negocian

1. **Nunca cambiar la firma de un SP.** El Framework Batch exige 6 parametros
   VARCHAR en los orquestadores, en este orden: `in_solicitud`,
   `in_nit_suscriptor`, `in_path_archivo`, `in_nemotecnico` (= MODO),
   `in_id_facturacion` (= LOTE), `in_fecha_ejecucion` (= FECHA). Los tres
   primeros no se usan y aun asi forman parte de la firma. Los gates NO usan
   esta firma: van `(VARCHAR, INTEGER)`.
2. **Rama `claude/elegant-carson-tqhcku`.** Nunca empujar a otra sin permiso
   explicito.
3. **No crear pull requests** salvo peticion expresa.
4. **Revisar el codigo de Teradata antes de decidir.** El documento funcional
   se equivoca; el codigo manda. Verificado tres veces en Unificacion y tres
   veces mas en Ordenamiento (EMA014, EMA025, DIR017).
5. **Certificar solo con datos mock.**
6. **Orden de despliegue: strct -> pgm -> dt.**

## El banco de pruebas local

`dt/banco/` replica el job de Jenkins sobre **PostgreSQL 16**, que esta
instalado en el contenedor. Corre los tres `deploy.par` en orden, archivo a
archivo. Existe porque Redshift **no compila el cuerpo de un procedimiento al
crearlo** y Jenkins era el unico modo de ejecutar una linea de SQL.

```
cd dt/banco && ./banco.sh init nueva && ./banco.sh fase strct
./banco.sh foto tras_pgm      # y ./banco.sh desde tras_pgm para re-correr en 2 s
```

**EL BANCO YA NO ES EL GATE.** Desde que el pipeline de Jenkins despliega y
corre la bateria **en Redshift real** (job DEV/DATABASE #370: e2e completo,
tablero y asercion final), la prueba que manda es esa. El banco se queda como
**chequeo previo de dos minutos** -- `./banco.sh fase pgm`, que compila los 116
archivos del paquete y verifica los objetos -- y ahi es donde sigue siendo rentable:
caza en dos minutos lo que en Jenkins cuesta commit, push, traslado y job, y
sin dejar DEV a medias. La bateria larga de 45 minutos se corre cuando
interesa una hipotesis barata, no para certificar.

**Un verde del banco NO certifica.** Degrada un `[REDSHIFT:112]` de
"desconocido" a "especifico de Redshift". Postgres es mas permisivo que Redshift
en cinco formas y mas estricto en tres; `banco/README.md` las lista una por una,
y la disciplina es: **un fallo local es una hipotesis hasta trazarlo al legado o
a la documentacion de Redshift. Nunca cambiar codigo correcto en Redshift para
contentar a Postgres.**

El banco pone de su lado un `ANALYZE` y unos indices sobre las tablas sembradas.
Es compensacion del motor, no un parche al repo: Redshift resuelve esos joins
por fuerza bruta columnar y Postgres en un nodo no.

**EL PIPELINE CORRE LA BATERIA DOS VECES Y EL BANCO UNA. CUARTO PUNTO CIEGO
(job DEV/DATABASE #412).** El ciclo controlado de Jenkins es
`RLLBCK_PRECHECK -> DDL_1 -> DPLY -> DDL_2 -> RLLBCK_FINAL -> DDL_3 -> compare
-> DPLY`: el **DPLY aparece dos veces** y la bateria entera corre dos veces
sobre el mismo cluster. Todo lo que una corrida escribe y el reset no borra
sobrevive de una pasada a la otra, de modo que **la primera sale verde y la
segunda falla**. El banco corre la bateria una sola vez y no ve nada.

Lo pago Novedades: `reset_mock.sql` -- que es el archivo **2 de deploy.par** (el 1 es la migracion de `info_basica`, D-NOV-04) --
no borraba una sola tabla suya. El FULL de la segunda pasada salio con
`bootstrap=f`, los DELTA siguientes leyeron el `MAX(watermark_nuevo)` de la
primera (`2026-06-15`) por encima del que ese FULL acababa de sembrar
(`2026-03-01`), la ventana por fecha se quedo vacia y `NOV-UB-12` lo cazo.

**La regla que queda: LO QUE UNA CORRIDA ESCRIBE, EL RESET LO BORRA**, y una
tabla de control nueva entra en `reset_mock.sql` **en el mismo commit que su
DDL**. Para reproducir a Jenkins en el banco hay que correr `fase dt` **dos
veces seguidas**; una sola pasada no prueba esto.

**Y el reset estaba DUPLICADO, que es lo que dejo que derivara.**
`run_reconocer_e2e_mock_full_delta.sql` lleva su propia copia en linea -- para
poder correr suelto -- y decia *"Mismo contenido que reset_mock.sql"* cuando ya
le faltaban el diccionario de via, el censo de escenarios, los siete
`mock_ord_*` y `cert_resultado`. Hoy las dos listas son identicas y asi hay que
mantenerlas: el `diff` de los `TRUNCATE` de los dos archivos tiene que salir
vacio.

## Politicas del pipeline

| Codigo | Causa | Como se evita |
|---|---|---|
| `REDSHIFT:112` | error SQL durante el deploy | **tumba el build** |
| `REDSHIFT:207` | BOM en un `.par` | UTF-8 **sin** BOM |
| `REDSHIFT:219` | basename de `RevSQL/` distinto a la linea de `rollback.par` | mismo nombre, sin sufijo `_rev` |
| `REDSHIFT:232` | `UPDATE`/`DELETE` de nivel superior sin `WHERE` | `WHERE` explicito, o `TRUNCATE` |
| `REDSHIFT:330/340` | tope de **1.200 celdas** del renderizador del snapshot DDL: **1 celda = 1 columna declarada por el paquete** | mantener el paquete por debajo de 1.200 columnas. Hoy `strct` va por 1.157 |
| `JENKINS:104/105` | rama sin ID de subtarea | nombrar la rama con la subtarea |

**Y OJO, QUE SON DOS ENGANCHES DISTINTOS Y SOLO UNO SALE DE LA RAMA
(2026-11-18).** Jira engancha la **rama** por la clave de su NOMBRE y el
**commit** por la clave de su MENSAJE. Son independientes: un commit con la
clave equivocada sube a la rama correcta, la rama figura actualizada en su
subtarea -- y el commit no aparece ahi, sino en la subtarea que nombre el
mensaje. El sintoma es que las dos lineas del panel Development no cuadran:
`1 branch -- Updated 2 minutes ago` junto a `10 commits -- Latest 2 days ago`.

**EL MENSAJE LLEVA LA SUBTAREA DEL REPO QUE SE TOCA, NO LA DEL CAMBIO**, que
es lo que se pago en D-DEMO-01: un solo arreglo en los tres repos se commiteo
con `SLCOPRBA-1449` en los tres, y los de pgm y dt se fueron a la subtarea de
strct. Esta tanda son **1449 strct, 1450 pgm, 1451 dt**.

**ARREGLARLO DESPUES CUESTA ROMPER UNA REGLA, Y POR ESO LA PREVENCION ES LO
UNICO QUE VALE.** El enlace no es un campo que Jira guarde: Bitbucket lo
DERIVA del mensaje y lo recalcula, de modo que no se borra desde la interfaz.
Lo unico que lo quita es cambiar el mensaje, y eso es `reset --soft` o
`--amend` mas `push --force-with-lease`, o sea **reescribir la rama de
Bitbucket entre despliegues**, que es lo que la bitacora prohibe.

*(Propuse primero un commit vacio hacia adelante con la clave buena: eso
arregla la subtarea que se quedo SIN su commit, pero no quita los commits
ajenos de la que los recibio DE MAS. El equipo lo rechazo -- "esto me parece
horrible, necesitamos quitarlos" -- y se reescribieron las dos ramas a
proposito, con el coste asumido: avisar a quien tuviera esos clones y
comprobar que no hubiera un build en vuelo. El arbol no cambio y el `ls-tree`
siguio dando 246 y 75.)*

**LA REGLA QUE QUEDA: la clave se comprueba ANTES de commitear**, repo por
repo, porque despues no hay salida barata. Es la segunda vez que esta familia
muerde: la primera fue con `SLCOPRBA-1353`, la historia padre, en vez de la
subtarea.

**EL `[REDSHIFT:330]` TUMBA UN DESPLIEGUE QUE SALIO EN VERDE, Y EL TOPE ES POR
PAQUETE (2026-11-16, SLCOPRBA-1449).** Hasta hoy esta tabla decia que el
`REDSHIFT:112` era "lo unico que tumba el build"; **ya no es cierto**. El
despliegue de strct ejecuto **los 51 scripts correctamente** -- los dos nuevos
incluidos, con su `[REDSHIFT:315]` cada uno -- y murio despues, en la
verificacion:

```
[REDSHIFT:340] Error en snapshot DDL_2 seccion COLUMN: Cannot add cell to
               table content: total cell count of 1200 exceeded.
ERROR: [REDSHIFT:330] Error generando snapshot 'DDL_2' en la seccion 'COLUMN'
Finished: FAILURE
```

**No es Redshift ni un tope del esquema: `Cannot add cell to table content`
habla de CELDAS de una tabla de informe**, es de la libreria con la que el
pipeline dibuja el snapshot, y 1.200 es un tope duro suyo. Redshift topa en
1.600 columnas **por tabla** y no tiene tope por esquema; la prueba de que el
motor no rechazo nada es que los 51 `CREATE TABLE` pasaron.

**LO QUE DEJA EL AMBIENTE, QUE ES LO QUE IMPORTA ANTES DE RELANZAR NADA.** El
fallo cae en `DDL_2`, justo detras del primer DPLY:

| Hecho | Consecuencia |
|---|---|
| el primer DPLY completo los 51 scripts | **los objetos SI estan en DEV** |
| `RLLBCK_FINAL` no llego a correr | **nada se revirtio** |
| el segundo DPLY no corrio | ese build **no tiene prueba de rollback** |
| el build figura `FAILURE` | el expediente de QA no refleja que el deploy si funciono |

**Y ESO ES PEOR QUE EL TOPE:** un `FAILURE` que no distingue "no se desplego"
de "se desplego y no se pudo documentar" obliga a reconstruir a mano que quedo
aplicado.

**EL TOPE ES POR PAQUETE, NO DEL ESQUEMA COMPARTIDO, Y LO PRUEBA EL VERDE DE
`pgm`.** Desplego contra el **mismo catalogo** -- mismo cluster, mismos tres
esquemas, con las dos tablas nuevas ya dentro -- y su `DDL_2` salio verde. Si la
seccion contara el esquema, habria muerto igual. (Sus 69 archivos con
`CREATE TABLE` son staging **dentro de cuerpos de procedimiento**, no objetos de
su paquete.) Y el modelo implica ademas que **cuenta TABLAS y no vistas**: con
vistas los numeros de abajo no cuadrarian.

**`1 CELDA = 1 COLUMNA`, Y YA NO ES HIPOTESIS: predice los dos resultados sin
ajustar nada.**

| | Columnas del paquete | Snapshot |
|---|---|---|
| antes del DPLY (`DDL_1`) | 1.219 - 26 = **1.193** | **verde** |
| despues del DPLY (`DDL_2`) | **1.219** | **rojo** |

**TRES AFIRMACIONES MIAS DE ESE MISMO DIA ERAN FALSAS**, y conviene que nadie
las herede:

| Dije | Lo correcto |
|---|---|
| *"un equipo ajeno puede tumbar nuestros builds creando una tabla suya"* | **falso**: el verde de `pgm` lo desmiente, el tope solo lo cruza el propio paquete |
| *"el tope esta MEDIDO: [1.175, 1.200]"* | era **hipotesis**: asumia `1 columna = 1 celda` sin medirlo. Hoy si esta medido y da **1.193** exacto |
| *"strct declara ~1.264 columnas"* | son **1.219**: mi `awk` no cerraba la ventana del bloque y se desbordaba entre archivos |

**RESUELTO BORRANDO SIETE TABLAS MUERTAS: 1.219 -> 1.157, con 43 de margen.**
Auditadas las 108 tablas contra los tres repos enteros, siete no tenian **ni un
escritor ni un lector**: las cuatro `bdm_datos.insumo_{telefono,celular,email,direccion}`
(45 columnas, residuo de un diseno anterior: el scoring lee
`bdm_tempo.stg_insumo_*`) y `bdm_stage.mock_ord_{escenario,rpu,score}` (17). Se
quedan `mock_ord_prioridad`, `mock_ord_ca_result` y `catalogo_sector_financiero`,
que **si tienen lector** aunque nadie las llene.

**Y EL TOPE DESTAPO UN DEFECTO LATENTE QUE VALE MAS QUE EL TOPE: LOS CUATRO
`insumo_*` ESTABAN DECLARADOS DOS VECES, COMO TABLA Y COMO VISTA.**
`01_ddl_ordenamiento.sql` los creaba como TABLA (entrada 18 de `deploy.par`) y
`04_vistas_insumo_ordenamiento_edf_views.sql` como VISTA (entrada 23), **con el
mismo nombre**. En DEV no se veia porque el nombre ya existia: el
`CREATE TABLE IF NOT EXISTS` no hacia nada y el `CREATE OR REPLACE VIEW`
funcionaba. **En un ambiente limpio el despliegue habria fallado** -- QA, UAT,
PROD -- porque no se puede reemplazar una tabla por una vista. Es la trampa del
`CREATE TABLE IF NOT EXISTS` otra vez, la misma del ancho de columna, y la
tercera vez que esconde algo que solo revienta en limpio.

**LAS CUATRO VISTAS SE QUEDAN Y TAMPOCO LAS LEE NADIE.** Cero columnas para el
snapshot y cero riesgo, pero son deuda anotada: si nadie las reclama, el sitio
de borrarlas es el commit que toque ese archivo.

Peticion en `dt/docs/PETICION_TOPE_SNAPSHOT_DDL_DEVSECOPS.md`, **ya no
bloqueante**: pide sobre todo que un fallo del snapshot no marque `FAILURE` un
despliegue correcto.

**LA LECCION DE METODO, Y ES LA QUINTA MEDIDA EQUIVOCADA DE ESTA BITACORA:** un
conteo hecho con una herramienta mal escrita es **una estimacion disfrazada de
medicion**, y no avisa. Las otras cuatro fallaban por formula o por muestra;
esta fallaba por el `awk`. Antes de publicar un numero propio, comprobar que la
herramienta que lo saca cierra bien lo que abre.

**EL TRASLADO A BITBUCKET LLEVA `deploy/redshift/` Y `.jenkins.yml`.** Nada de
`CLAUDE.md`, `validar.sh`, `docs/` ni `banco/`: Bitbucket es el repo de
despliegue y Jenkins solo lee `sourcePath`, `orderFile` y `sqlFolder`, todos
dentro del paquete. **El `.jenkins.yml` es la excepcion y se anadio el
2026-10-22**, porque es lo que ELIGE el pipeline y Jenkins lo lee de la rama de
Bitbucket, no de GitHub. Los repos `DB_DS_*` son nuevos y nacen de una
**plantilla de Terraform**: su `.jenkins.yml` declara `tech: terraform`, de modo
que el build se va al pipeline TERRAFORM y muere en `sonarQubeScan` con
`SONARQUBE:101` **sin mirar una linea de SQL y sin tocar DEV** (DEV/TERRAFORM
#74615, SLCOPRBA-1444). El bueno declara `tech: database`, `language: redshift`,
`application: dba_rncr_batch` y el `type`/`order` de cada repo: `struct`/1,
`program`/2, `data`/3.
  **Y las cinco carpetas de la plantilla se borran** -- `demo`, `develop`,
  `qa`, `trunk` y `production` --: son entornos de Terraform y el unico que las
  nombra es ese mismo `.jenkins.yml`. `.gitignore` y `README.md` se quedan.
**La linea de `git checkout ... -- validar.sh CLAUDE.md` sigue siendo un
error**: ensucia el diff que alguien tiene que revisar. Decision del equipo,
SLCOPRBA-1355. Consecuencia asumida: los chequeos de `validar.sh`
viven solo en el repo de trabajo; si alguna vez hacen falta del lado de
Bitbucket, el sitio es un paso del pipeline, no el repo.

**EL `[REDSHIFT:419]` NO SALE: ES DEL PIPELINE, NO DEL REPO.** Lo cierra una
prueba que no admite lectura alternativa: **STRCT desplego verde un dia y al
siguiente fallo identico, con el mismo paquete y sin un commit de por medio.**
Cuatro hipotesis mias cayeron por buscar la causa en el repo. Escalado a
DevSecOps. El paquete esta verificado contra el remoto de Bitbucket.

**Y EL CONTEO DE ARCHIVOS ES POR REPO, QUE ES LO QUE ESTA LINEA DABA MAL
(2026-12-13).** Decia **151** a secas, como si fuera el numero del paquete, y
es el de **dt**. Medido hoy sobre `claude/happy-einstein-k6okvc`:

| Repo | Archivos bajo `deploy/redshift` |
|---|---|
| strct | **106** |
| pgm | **250** |
| dt | **75** |

Lo pago un bloque de traslado que asertaba 151 en strct: paro en seco con el
paquete **completo**, 106 de 106. Un falso rojo, no un fallo. **La leccion de
metodo es la de siempre, una vuelta mas: un numero propio se deriva, no se
recuerda.** Hoy el bloque saca el esperado de
`git ls-tree -r --name-only github/<rama> -- deploy/redshift` tras el fetch, de
modo que no hay literal que envejecer, y **lo que zanja sigue siendo el hash de
arbol**: `git rev-parse <ref>:deploy/redshift/SLCOPRBA-1353` en los dos lados.
Medido en el traslado de strct de hoy: `9af81e25...` identico, commit `546b9a3`
sobre `feature/SLCOPRBA-1449-strct-reales`.

**EL ONBOARDING DE DEVSECOPS ES UN PASO APARTE, Y LOS REPOS NUEVOS NO LO
TIENEN (job DEV/DATABASE #451).** Con el `.jenkins.yml` correcto el build
llega al pipeline de DATABASE y valida el paquete entero -- `[BITBUCKET:414]`
49 scripts, `[REDSHIFT:210]` 49 de deploy, `[REDSHIFT:215]` 49 de rollback,
`[REDSHIFT:211] Rollback disponible: 'true'` -- y **muere despues**, en
`redshiftValidateRuntime()`:

```
[REDSHIFT:151] Validando onboarding Redshift para 'COAWSPPR/DB_DS_RCNCR_BTCH_RDSHFT_STRCT'
ERROR: [REDSHIFT:156] El repositorio ... no tiene onboarding Redshift en DevSecOps
```

No es del paquete y no se arregla desde el repo: es un alta que hace
DevSecOps, repo por repo. Peticion redactada en
`dt/docs/PETICION_ONBOARDING_REDSHIFT_DEVSECOPS.md`. **No confundirlo con el
`[REDSHIFT:419]`**: aquel caia en silencio a la ruta legacy sin decir por que;
este dice exactamente que falta.

**Y EL ALTA ES POR REPO *Y POR AMBIENTE*: `[REDSHIFT:158]` ES OTRO CODIGO
(job DEMO/DATABASE #202, 2026-11-24).** El mismo `redshiftValidateRuntime()`
tiene dos fallos distintos y conviene no confundirlos:

| Codigo | Que dice | Que falta |
|---|---|---|
| `[REDSHIFT:156]` | *"El repositorio ... no tiene onboarding Redshift en DevSecOps"* | el repo entero no esta dado de alta |
| `[REDSHIFT:158]` | *"AWS Reconocer Redshift Reconocer no tiene configuracion para el ambiente demo"* | el repo **si** esta de alta y le falta **el ambiente** |

Lo pago el primer despliegue a DEMO de `COAWSPPR/DB_RCNCR_BTCH_RDSHFT_DT`
-- **sin el `DS_`: es otra familia de repos que la del 156** --, que lleva
meses desplegando en DEV y QA y en DEMO murio sin tocar nada.

**EL PAQUETE PASO ENTERO Y EL AMBIENTE QUEDO INTACTO**, que es lo que hay que
saber antes de relanzar: `[REDSHIFT:419]` detecto el paquete, `[BITBUCKET:414]`
lo genero, `[REDSHIFT:210]` conto 1 script de deploy, `[REDSHIFT:215]` 1 de
rollback y `[REDSHIFT:211] Rollback disponible: 'true'`. El `error` cae en
`Before deploy`: **cero sentencias corrieron**. De paso confirma que la
reduccion del `deploy.par` de dt llego a Bitbucket -- `Scripts deploy: 1`.

**LA CONSECUENCIA NO ES DEL BUILD, ES DEL CHG.** DEMO es el *ambiente
inmediatamente anterior* cuya evidencia exige la politica de Gestion del
Cambio. Sin verde en DEMO **no hay evidencia que adjuntar al CHG de
produccion**: esto no retrasa un build, retrasa la radicacion.

**Y SE ENCENDIO UN AVISO QUE ANTES NO ESTABA, POR LA REDUCCION A UNA ENTRADA.**
Con el `deploy.par` en 17 entradas el detector imprimia `data + struct +
program`; con una sola imprime `[REDSHIFT:209] Tipos detectados: 'program'`, y
por archivo marca `SQL/run_reconocer_e2e_real_full.sql` como `program` y su
`RevSQL/` como `struct`. El `.jenkins.yml` de dt declara `type: data`, **de
modo que el tipo detectado ya no casa con el declarado**. Hoy no lleva codigo
de error y el build sigue -- murio por el 158, no por esto --, pero es
exactamente la hipotesis que esta bitacora dejo anotada en el `[REDSHIFT:209]`:
si algun gate futuro lo exige, **dt es el que no casa**, y la causa es haber
dejado el paquete en un solo `CALL`.

**Y OJO AL `[REDSHIFT:209]`, que es informativo HOY:** el detector imprime
`Tipos detectados: 'data + struct + program'` para el paquete de `strct`, y
por archivo marca `00_prerequisitos_schemas.sql` como `struct + program` (crea
una funcion) y los catalogos como `data + struct` (llevan `INSERT`). No lleva
codigo de error y el build sigue. **Es hipotesis, no dato**, que algun gate
futuro exija que el tipo detectado case con el `type` del `.jenkins.yml`; si
alguna vez sale un error por ahi, el sitio es este.

**EL DATASHARE YA NO BLOQUEA: LAS NUEVE RELACIONES RESPONDEN (2026-10-22).**
Medido una por una, no estimado. El ticket a EDF esta RETIRADO y
`dt/docs/PETICION_RELACIONES_ENMASCARADAS_DATASHARE.md` conserva la evidencia
relacion por relacion.

| Como se confirmo | Relaciones | Dato |
|---|---|---|
| job #454, carga de `catalogo_sector_financiero` | `xpm`, `xpm_location`, `xpm_location_val_contactinformations`, `xpm_counterparties` | **1.188 filas** de un INNER JOIN de las cuatro |
| job #458, via real de Novedades | `xpm_personalinformation`, `xpm_chamberofcommerce` | **124.263 filas** en `mat_info_actividad_economica` |
| job #458, error `42703` y no `XX000` | `xpm_bestidentifications` | el error es de columna, no de mascara |
| `COUNT(*)` en DBeaver contra DEV | `xpm_bestaccounts`, `xpm_bestaccounts_val_frequentbehaviour` | **1.231.183** y **1.726.424** filas |

**Y LAS 94 COLUMNAS QUE LEEMOS ESTAN VERIFICADAS CONTRA EL CATALOGO DE DEV
(2026-11-27): 94 de 94 existen, cero faltan**, y las nueve se dejan ejecutar,
de 699.626 a 1.730.942 filas. La consulta que lo comprueba, para repetirlo en
QA, DEMO y PDN, es `dt/docs/datashare/verificar_campos_edf.sql`, y **se lanza en
el CONSUMIDOR** -- nuestro cluster, donde el datashare se monta como
`ds_dba_rncr_batch` --, nunca en el productor de EDF.

**DOS COSAS QUE ESA MEDICION DEJO Y NO ESTABAN EN NINGUN SITIO:**

1. **Leemos el 27% de lo que EDF publica: 94 columnas de 351.**
   `xpm_bestaccounts` declara 94 y usamos 13. Es margen, no deuda: si hace
   falta otra caracteristica, el dato probablemente ya esta y no hay que
   pedirlo.
2. **TODA columna de texto llega como `character varying(16383)`**, sin el
   ancho de su dominio. **Eso convierte el defecto de `info_basica` en una
   REGLA**: cualquier texto del datashare puede desbordar un destino mas
   estrecho, los once `CAST` de `v_xpm_persona_basica` no son opcionales, y
   toda columna nueva necesita el mismo trato.

**El sintoma era real**: Redshift rechaza con
`XX000: cross-cluster query of the masked relation "<rel>" is not supported`,
y eso tumbo el job #453. Lo que fue falso tres veces fue el ALCANCE.

**ESTA SECCION ESTIMO EL ALCANCE TRES VECES Y LAS TRES SALIO MAL**, en las dos
direcciones: **cinco** leyendo las flechas de un pantallazo (por defecto: la
sonda para en el primer error), **nueve** tomando el inventario de EDF (por
exceso: el inventario dice que politica existe, no cual bloquea hoy) y **cinco
otra vez** tras medir cuatro (seguia siendo estimacion). **La medicion completa
dio CERO.**

**La leccion, y vale para cualquier dependencia externa: un inventario no es
una medicion, y una sonda que para en el primer error no mide el universo.** Lo
unico que cierra una pregunta asi es consultar las N relaciones hasta el final.

**Y UN DATO DE ENTORNO QUE COSTO UN RATO:** en DBeaver la conexion abre en la
base `dba`, donde **no existen** `bdm_datos` / `bdm_tempo` / `bdm_stage`. Hay
que cambiar a la base del pipeline antes de consultar nada nuestro; las del
datashare funcionan desde cualquiera porque llevan las tres partes del nombre.

**Lo que NO bloquea, y es lo que despisto hasta ahora:** `CREATE OR REPLACE
VIEW` funciona, porque no ejecuta la consulta. El error sale la primera vez
que algo la EJECUTA, y el primer sitio que lo hacia era la carga de un
catalogo. El mock no se entera: vive en `bdm_stage`.

**Dos cosas se corrigieron de nuestro lado el 2026-10-22, y las dos eran
defectos reales:**

| Que | Por que |
|---|---|
| `02_catalogos_ordenamiento.sql` ya no carga `catalogo_sector_financiero` del datashare | era el **unico** archivo de DDL que consultaba el datashare al desplegar. Ataba la estructura a que el dato existiera, y el resultado era el mismo: el log del #453 imprime `catalogo_sector_financiero \| 0`. La tabla se queda, vacia; la bandera ya estaba documentada como ruido |
| `RevSQL/00_prerequisitos_schemas.sql` ya no hace `DROP SCHEMA bdm_stage` | su premisa era falsa -- decia "es nuestro y solo tiene semillas mock" y en DEV tiene **23 objetos ajenos**: la sandbox `pp9999_*` entera y seis funciones `sp_ordenamiento_*`/`sp_geo_*`. Fallaba en cada RLLBCK_PRECHECK con `[REDSHIFT:112] codigo 8`. Un rollback que falla siempre no es un rollback; nuestras tablas de ahi las borran `02a_rollback` y `02c_rollback`. `validar.sh` lo exceptua del chequeo 11, como a los otros dos esquemas compartidos |

**EL CLUSTER DE DEV YA NO SE PAUSA: ESTA SIEMPRE ARRIBA (SLCOPRBA-1355).**
Hasta ahora esta seccion decia que se pausaba a diario sobre las 19:00 de
Bogota y que ahi terminaba la ventana de despliegue. **Ya no hay ventana**: se
puede lanzar a cualquier hora. Lo que sigue en pie es el dato historico, que
es lo unico que esa nota aportaba al 419: el #372, el #373 y el #374 se
lanzaron entre las 18:00 y las 19:00 **con el cluster arriba**, de modo que la
pausa nunca explico esos fallos.

**LO QUE SE COMPROBO SOBRE EL 419, Y LO QUE NO.**
Cuando el detector encuentra el paquete imprime
`[REDSHIFT:419] Paquete detectado en 'deploy/redshift/<id>'`; cuando no, cae
en silencio a la ruta legacy y el job muere con
`NoSuchFileException: .../deploy/redshift/deploy.par`, antes del stage de
despliegue y **sin tocar DEV**. Eso esta comprobado en los jobs #372, #373 y
#374, que fallan los tres con la misma firma.

**La causa raiz NO esta establecida, y tres explicaciones mias ya cayeron.**
Estan aqui para que nadie las vuelva a pagar:

| Hipotesis | Estado |
|---|---|
| "El paquete desaparecio de la rama" | falsa segun `git ls-files`: 151 archivos, ruta correcta. Pero ojo al parrafo de abajo: esa comprobacion no valia |
| "El commit no toca `deploy/redshift/`" | **sostenida solo para el #372** (`6a125a7` cambiaba unicamente `CLAUDE.md` y `validar.sh`): un commit asi tumba el build en vez de no hacer nada |
| "Un `push --force` deja a Jenkins sin changeset" | **caida con el #374**, que fallo igual |

**LA LECCION QUE SI VALE, Y ES DE METODO: `git ls-files` NO SIRVE PARA ESTO.**
Lee el indice local; Jenkins construye el remoto de Bitbucket. La comprobacion
correcta es
`git ls-tree -r --name-only origin/<rama> -- deploy/redshift`, y hay que
correrla **despues del push**, en el clon de Bitbucket.

**Y hay un modo de fallo real en la secuencia del traslado** (`migra418.sh:88-92`):
`git rm -r --cached deploy/redshift` borra el paquete del indice *antes* de que
`git checkout github/<rama> -- deploy/redshift` lo reponga. PowerShell no
encadena con `&&`, asi que si la copia falla, el `git commit` y el `git push`
siguientes se ejecutan igual y **suben el borrado**. Verificar con
`git ls-files` entre el `checkout` y el `commit`, y con `git ls-tree` contra el
remoto despues del `push`.

**Nunca reescribir la rama de Bitbucket entre despliegues**, y repuesto lo que
falte, seguir siempre con un commit normal hacia adelante que toque un archivo
del paquete.

## El ciclo GEO mock: que se certifica y que no (SLCOPRBA-1355)

**Los cinco criterios GEO estaban bloqueados por INFRAESTRUCTURA, no por logica.**
De modo que ni el `UNLOAD` escribia en S3 ni el `COPY` leia. Eso tumbaba CA-01 y
dejaba CA-02..CA-05 sin forma de ejercitarse.

**ERAN DOS BLOQUEOS Y ESTA SECCION SOLO CONTABA UNO (2026-10-27).** Decia, en
redondo, que el problema era de permisos: que el rol `rcncr-batch-redshift-geo`
no estaba asociado al cluster. Es cierto y sigue en pie, pero es **la mitad**.

| # | Bloqueo | Como se supo | Estado |
|---|---|---|---|
| 1 | el rol **no esta asociado al cluster** | `UnauthorizedException: role ... is not associated to cluster` (job #484) | **RESUELTO 2026-10-29** |
| 2 | **el bucket de destino NO EXISTIA** | consola de S3 de la cuenta `647096294147`, filtro `rcncr`, todas las regiones: cuatro buckets y ninguno era el de GEO | **RESUELTO 2026-10-29** |

Los dos se cerraron con las dos pruebas que estan mas abajo, en
"EL `UNLOAD` ESCRIBE Y EL `COPY` LEE". Lo de aqui queda como historia: es el
ejemplo de un fallo tapando a otro, que es lo que vale la pena recordar.

**El segundo estaba TAPADO por el primero**, porque Redshift valida el rol antes
de resolver la ruta y **el motor para en el primer error**. Aunque se hubiera
asociado el rol, el `UNLOAD` habria seguido fallando. Es la misma leccion del
ancho de columna de `info_basica` y de las relaciones enmascaradas, por tercera
vez en el mismo mes: **un fallo con nombre propio puede estar escondiendo otro
detras, y el verde del primero no prueba nada del segundo.**

**Y LOS NOMBRES QUE TRAIA `geo_config` ERAN INVENCION NUESTRA.** `rcncr-batch-geo-<env>-<cuenta>`
y el rol `rcncr-batch-redshift-geo` no existian en ninguna cuenta. La convencion
real es la de la propia cuenta, y la infraestructura ya esta desplegada por IaC
con ella:

```
bucket    <env>-<cuenta>-rcncr-ws5-geo
iam_role  arn:aws:iam::<cuenta>:role/BURoleFor-<env>-<cuenta>-rcncr-ws5-redshift-geo
```

Corregidos los cuatro ambientes en `03_ddl_geo.sql`. **Solo DEV esta verificado
contra la consola**; para PROD, UAT y TEST el token sale de la etiqueta en
minuscula y es hipotesis: si la cuenta usara `pro` o `qa`, son dos literales por
ambiente.

**CAMBIAR EL LITERAL DEL `INSERT` NO BASTA, Y ESO ES LO QUE HAY QUE RECORDAR.**
La siembra lleva `WHERE NOT EXISTS (SELECT 1 FROM bdm_datos.geo_config LIMIT 1)`:
siembra **solo si la tabla esta vacia**. Donde ya hay filas -- DEV -- el valor
viejo sobrevive para siempre. Por eso el commit lleva ocho `UPDATE` idempotentes
con `WHERE` por ambiente y parametro. **Mismo patron que `CREATE TABLE IF NOT
EXISTS` escondiendo un ancho: funciona en limpio y falla donde ya hay datos.**

Peticion completa, con permisos minimos y como se verifica, en
`dt/docs/PETICION_INFRAESTRUCTURA_GEO_S3_IAM.md`.

**La salida fue sustituir el viaje a S3, no simular mal el resto.** Cuatro
piezas nuevas y un interruptor:

| Pieza | Que es |
|---|---|
| `s3_enabled` en `geo_config_mock` | vale `'0'` y hace que `sp_geo_exportar_insumo_mock` **omita** el `UNLOAD`. El Lote queda en `exportado` en vez de `fallido`, y **CA-01 se desbloquea solo**: el evaluador ya tenia `WHEN lc.estado = 'exportado' THEN 'PASSED'` |
| `bdm_stage.mock_geo_respuesta` | **es el archivo de vuelta**, con las mismas 32 columnas crudas del contrato |
| `sp_geo_simular_arcgis_mock` | el doble del sistema EXTERNO. No es un port, y el nombre lo dice |
| `sp_geo_cargar_georreferenciacion_mock` | espejo del cargador. **Difiere en UNA sentencia**: el `COPY` pasa a `INSERT ... SELECT` |
| `sp_geo_reenganchar_r3_mock` | espejo del reenganche. Solo cambian tres nombres |

El alcance del tablero paso de **45 a 50** criterios.

**CERRADO EN REDSHIFT REAL: job DEV/DATABASE #402, tablero en 50 de 50 y
cero pendientes.** Los cinco pasaron con estos numeros: `CA-01` Lote
`exportado` con 103.000 candidatos; `CA-02` 14.000 geocodificadas y 89.000
`U`; `CA-03` Lote `cargado` con `fase_fallo` y `ultimo_error` en NULL;
`CA-04` 14.000 aptas entraron a la Regla 3; `CA-05` cero aptas y Regla 3
omitida sin excepcion. Y lo que mas importaba: **`tipo 3 = 5000 contra 5000`
antes del ciclo**, con `R3-01..R3-10` intactos.

**Con eso, GEO ENTRO EN EL GATE.** `sp_cert_asercion_final.sql` ya no lleva
`bloque <> 'GEO'`: un FAILED en cualquiera de los cinco tumba el build.

**Y SE RETIRO EL BLOQUE QUE LOS DABA POR BLOQUEADOS.**
`sp_cert_evaluar_criterios_mock` insertaba `CA-02..CA-05` como BLOQUEADO en
cada fase. Con el ciclo mock certificandolos, esas filas eran falsas: el
titular daba PASSED y el pivote por fase seguia diciendo BLOQUEADO en el
mismo informe. **Un tablero que se contradice a si mismo no se cree ni cuando
acierta.** Ahora los escribe solo `sp_cert_geo_mock`, con `modo = 'GEO'`, y
el pivote tiene su columna `geo` -- columna aparte, no una quinta fase, porque
el ciclo GEO corre una vez y no por fase.

**~~LO QUE SIGUE SIN CERTIFICARSE~~ CERRADO: EL `UNLOAD` ESCRIBE Y EL `COPY`
LEE (2026-10-29).** Esta seccion decia, y lo repitio en cada lectura del 50/50,
que esas dos sentencias eran el riesgo no certificado. Ya estan medidas contra
el bucket y el rol reales de DEV, no en mock:

| Prueba | Resultado |
|---|---|
| `UNLOAD ('SELECT 1')` a `reconocer_input/` | **verde en 0,698 s**, y el objeto `prueba_unload_000` de 2 B aparecio en S3 en el mismo segundo |
| `COPY` desde `reconocer_output/` de un `.gz` delimitado por `|` con cabecera | **`2 record(s) loaded successfully`**, las dos filas en la tabla |

Con eso **los dos bloqueos de la tabla de arriba estan resueltos**: el rol SI
esta asociado al cluster y el bucket SI existe. Lo que queda de GEO es logica,
y esa ya esta certificada por el ciclo mock.

**Y LA PRUEBA ENSENO ALGO QUE NO ESTABA ESCRITO: LA POLITICA DEL ROL ES POR
PREFIJO Y POR ACCION.** No es un defecto, es minimo privilegio bien hecho, y
sigue el flujo del dato -- Redshift escribe la entrada, ArcGIS escribe la
salida, Redshift lee la salida:

| Prefijo | `PutObject` | `GetObject` |
|---|---|---|
| `reconocer_input/` | **si** (medido) | **no** (medido: `S3ServiceException ... not authorized to perform: s3:GetObject`) |
| `reconocer_output/` | no probado | **si** (medido) |
| cualquier otro (`prueba_copy/`) | **no** (medido: `s3:PutObject` denegado) | no probado |

**La consecuencia practica, que es la que cuesta una hora si no esta escrita:
el `COPY` NO se puede probar con un viaje de ida y vuelta desde Redshift.** El
rol no puede escribir donde si puede leer. Hay que subir el archivo a
`reconocer_output/` **con un usuario de AWS, no con el rol**, y entonces leerlo.
Eso no es un apano: es la prueba realista, porque el `COPY` solo ejercita
archivos que puso otro, que es justo lo que hara ArcGIS.

**Y AL HACERLO, BORRAR EL ARCHIVO ENSEGUIDA.**
`sp_rcn_geo_02_buscar_resultados.sql:125` hace `COPY` de **todos los archivos
del prefijo**, sin filtrar por nombre: lo que quede ahi se lo come la siguiente
corrida real como si fuera respuesta de ArcGIS.

Todo lo demas -- gates de estado y de conteo, conciliacion de tipos, los tres
rechazos, los tres `UPDATE` por Status y las dos ramas del reenganche -- es el
mismo SQL.

**EL CABLEADO YA EXISTIA Y NADIE LO SABIA.**
`02b_vistas_insumo_mock.sql` define `v_mock_ubicacion_estandarizada` con un
`COALESCE` de la latitud propia con la de `geo_atributos_mock` por `LEFT
JOIN`. O sea que lo que el cargador mock escribe entra en la Regla 3 por el
mismo camino que en produccion. Faltaba quien escribiera, no por donde.

**LA TRAMPA QUE CASI CUESTA EL TABLERO DE UNIFICACION.** Un simulador que
geocodificara las ~103.000 ubicaciones candidatas le daria a la Regla 3
coordenadas que antes no tenia, apareceria con pares nuevos y moveria los
conteos exactos de `R3-02`..`R3-10`, que estan en PASSED. Certificar GEO
rompiendo Unificacion no es certificar. Por eso el modo `'M'` **solo devuelve
geocodificada la ubicacion que YA tenia coordenadas en el mock, y con esas
mismas coordenadas**. El insumo de la Regla 3 queda byte a byte igual.

**Y UNA DE ORDEN:** el ciclo GEO mock corre **entre la convergencia y el
tablero**, nunca dentro del e2e. El cargador mueve el Lote a `cargado` y CA-01
exige verlo en `exportado`: metido dentro, CA-01 se caeria por un efecto de
orden y no por un defecto.

**GEO NO ES BLOQUEANTE (2026-10-20, regla del negocio: ArcGIS todavia no
procesa).** El ciclo de Unificacion hace dos cosas, cada una en su propio
bloque de excepcion: exporta los candidatos (`sp_geo_exportar_insumo`) y busca
resultados (`sp_rcn_geo_02_buscar_resultados`, que hace COPY de
`reconocer_output/geo_result_*` y `distancias_result_*` y carga los Lotes en
`exportado` que tengan filas). Un fallo deja la traza `geo` en `fallido` y la
corrida sigue con la R3; un Lote sin respuesta se queda en `exportado`, no en
`fallido`. Antes un `RAISE` del export abortaba la Unificacion entera.
**Los candidatos de un Lote `fallido` o `vencido` vuelven a salir** (vencido =
sin respuesta en `dias_espera_arcgis` dias, 7 por defecto); antes quedaban
fuera para siempre. **Los cargadores leen el contrato de `Salida_Geo.pdf`**
(Status en la 26 o la 27, latitud 12, longitud 13; distancias en su orden) con
la llave en BIGINT: hasta esa fecha leian otras columnas y rechazaban el
100 % (D-EDF-05, D-GEO-03/04/06/07). En la bateria la busqueda mock no
encuentra nada -- `mock_geo_respuesta` esta vacia hasta `run_geo_ciclo_mock.sql`
y la trunca el reset --, de modo que CA-01..05 no cambian.

**Al generar un espejo por sustitucion, anclar el corte de cabecera a
principio de linea.** Un `t.index('CREATE OR REPLACE PROCEDURE')` engancha la
primera aparicion, que esta **dentro de un comentario** (`-- Objeto en
bdm_datos; idempotente (CREATE OR REPLACE PROCEDURE).`), parte la linea en dos
y deja un `)` suelto. Lo caza el chequeo de parentesis de `validar.sh`, no el
de sintaxis.

`rollback.par` es el reverso exacto de `deploy.par`, modulo el prefijo
`NN_rollback_` en los archivos numerados. Todo archivo sin prefijo numerico
conserva su nombre en `RevSQL/`.

## Novedades (P0035): el tercer proceso, arrancado por Ubicacion

**Novedades NO depende de las Fases 1-3 del Ordenamiento.** Buscados
`MATERIALIZA`, `CTA_ATRIBUTOS`, `CTA_TOTALES`, `CONCAT_ATRIBUTOS`,
`CALC_UBICACIONES`, `UBIC_DIRECCIONES` y `FINAL_UBIC` en los 406 KB de
`Novedad.sql`: **cero coincidencias**. Lo unico que toma del Ordenamiento es
`ORDEN_PRIORIDAD` (`Novedad.sql:8347`), que `sp_ordenamiento_consolidacion_edf`
ya escribe. Eso es lo que desbloqueo la vertiente: no faltaba F1-F3.

El legado son **diez** SPs en `Novedad.sql`, no nueve -- existe tambien
`PRO_Novedad_Linea_PICalculados_Ctls` (`:4066`), que el `111.BTQ` no invoca y
el `140.BTQ` si -- mas cuatro scripts de malla. `Mosaic` queda fuera por
decision legal, y **no toca Ubicacion**: su predicado aparece una sola vez en
todo el archivo, en `:2482`, dentro de `Info_Basica`.

**SE EMPIEZA POR UBICACION PORQUE ES PRODUCTOR PURO.** No lee ninguna temporal
ajena y cuatro de los demas leen su etapa 9: `Contact` (`:288`, `:358`, `:433`,
`:615`), `Indic_Movilidad` (`:1721`), `Punto_Interes` (`:4808`) y
`Ubi_Agregada`, que la usa en once puntos. *(Decia antes `Catalogo`, `Historial`
y `PICalculados_Ctls` en esas mismas lineas; verificado contra `Novedad.sql`
el 2026-10-20, las lineas son de los SP que se nombran ahora.)* **Por eso las dos salidas son
contrato publico y su DDL esta pinada en `strct`**: `stg_nov_ubica_etapa_9`
con 42 columnas y `stg_nov_ubica_etapa_2` con 15. Un `CTAS` dejaria que el
tipo lo infiriera la consulta y el contrato cambiaria sin avisar.

**EL SP NO INSERTA EN `MAT_INFO_UBICACION`, y conviene saberlo antes de
buscarlo.** Termina en las dos etapas; la carga la hacen los TPT:
`etapa_9 -> Vstg_Reconocer_Info_Ubica (120.TPT:86-176) -> WHERE Severidad <> -1
(130.TPT:215) -> UPSERT (130.TPT:573-703)`. Por eso el port son dos piezas.

| Pieza | Donde |
|---|---|
| Contratos, tabla final y control | `30_ddl_novedades.sql`, `30b` mock, `31_ddl_nov_control.sql`, `31b` mock |
| Tablero de 32 criterios | `33_ddl_cert_criterios_nov.sql` |
| El port y su espejo | `sp_novedades_ubicacion_{edf,mock}.sql` |
| La pieza de los TPT | `sp_novedades_cargar_mat_ubicacion_{edf,mock}.sql` |
| Control y orquestador | `sp_nov_control_*`, `sp_novedades_ciclo_edf.sql`, `sp_novedades_mock_ciclo.sql` |
| Evaluador y tablero | `sp_cert_evaluar_criterios_nov_mock.sql`, `validacion_certificacion_nov.sql` |
| Lo que hay que pedir | `docs/PETICION_CATALOGOS_NOVEDADES.md` |

**EL CATALOGO DE CRITERIOS SALE DEL CODIGO, NO DE UN DOCUMENTO.** Unificacion
y Ordenamiento tienen su RF; Novedades no. Cada criterio cita la linea del
legado de la que sale, y si algun dia aparece un documento funcional hay que
revisarlo contra el.

**SEIS TRAMPAS DEL LEGADO, LOCALIZADAS Y PORTADAS LITERALES:**

| Que | Donde |
|---|---|
| `FLAG_OP` referencia el alias de una columna definida **dos lineas despues**. Teradata lo resuelve, **Redshift no**: hay que repetir el `CASE` | `Novedad.sql:8392-8396` |
| `V_CARGA_FULL` lee `REC_MTDAT.LOG_TD` con el esquema **hardcodeado**, ignorando el parametro | `:7366-7372` |
| Centinelas de nulo inconsistentes: `''` y `'-1'` en la etapa 9, `'SV'` en las agregaciones, y la etapa 2 une por igualdad en esas tres columnas. **En el legado no rompe**: la etapa 9 ya aplica el `COALESCE`. ~~En Redshift si: el port deja CIUDAD y DEPARTAMENTO en NULL~~ **Corregido 2026-10-21 (D-NOV-05):** la etapa 9 escribe `''`, como el legado, y la etapa 2 ya casa | `:8354`, `:8374`, `:8502-8504`, `:8649-8651` |
| La homologacion de fuente **jamas se aplica**: el `COALESCE` interno nunca da NULL. La fuente sale de `V_FUENTE`, y `'CAM'` solo cuando no hay coincidencia (no "todo sale `'CAM'`", como decia esta fila) | `:8635` |
| `TMP_UBICA_ETAPA_0` es **codigo muerto**: se crea, se analiza y se borra sin que nadie la lea. No se porta | `:7514`, `:8723` |
| **`FLAG_OP = 'E'` es codigo muerto, y con el la unica via de BAJA.** La etapa 1 anti-une `V_BLOQUEO` y la etapa 9 vuelve a unirla por la MISMA llave para preguntar por `FECHA_BLOQUEO`: lo que sobrevivio no esta en la tabla, asi que nunca da TRUE | `:7590-7594` contra `:8393`, `:8416` |

**LA SEXTA ARRASTRA AL TPT Y CAMBIA DOS CRITERIOS.** `Severidad = 2` -- el
borrado -- sale UNICAMENTE de `WHEN STG.FLAG_OP = 'E' THEN 2`
(`120.TPT:163`), de modo que **el UPSERT de `130.TPT` nunca borra una fila.**
*(Esta frase seguia con "el AS-IS solo inserta y actualiza", y es falso:
`111.BTQ:817-836` hace `DELETE ... ALL` de las siete `MAT_*` antes de cargar.
**El AS-IS reconstruye la foto completa en cada corrida** y las novedades
reales salen de las vistas `*_Delta` contra las copias `BK_*`
(`120.TPT:455-602`). Decidido el 2026-10-20: el contrato de Novedades es foto
completa + delta.)* `NOV-UB-13` y `NOV-UB-15` decian "el mock no
siembra ubicaciones bloqueadas", como si faltara un arquetipo. **Era falso, y
ningun arquetipo lo desbloquea**: verifican una rama que el legado no puede
tomar. Ahora exigen cero bajas, que es la paridad real, y estan en PASSED.

**Y DE PASO CORRIGIO UNA DIVERGENCIA NUESTRA.** Nuestro filtro de la etapa 1
era `COALESCE(rpu.bloqueado, 0) = 0`, que excluye la FILA; el legado excluye el
ID entero. No es lo mismo porque **`cod_dw_persona_ubic` NO es unico en el
datashare** (568.657 filas para 142.067 ids, ~4:1): una hermana sin bloquear
pasaba y el `MAX(bloqueado)` de la etapa 9 le ponia `'E'`. Eramos mas anchos
que el legado. Hoy es un anti-join, igual que el original. **En el mock no
cambia nada**, porque alli el id es unico por construccion.

**Y CINCO COLUMNAS QUE EL LEGADO DEJA EN BLANCO POR ESA RUTA**, que no son un
defecto del port: `REPORTADO_DESDE`, `ULTIMO_REPORTE`, `FUENTE`,
`NUMERO_REPORTES` y `NUMERO_ENTIDADES` salen NULL y 0 **literales**
(`:8358-8363`). Sus valores reales viven en la etapa 2, que esa ruta no
consume.

**DECISION CERRADA (SLCOPRBA-1355): esas cinco NO se pueblan, y el `'CAM'` de
la fuente NO se corrige.** Se reproduce el legado tal cual. Dejan de ser
divergencias abiertas: son el comportamiento esperado, y `NOV-UB-09` verifica
que SIGAN en blanco. No volver a abrirlas como si fueran un defecto.

**EL CONTROL DE DELTA NO ES UN PORT: ES DISENO NUEVO, y el motivo es que el
del legado esta INOPERATIVO.** `111.BTQ:64-65` hace
`DELETE FROM LOG_TD WHERE Nombre_Proceso = 'P0035_Extractor_Novedades'` **al
inicio de cada corrida**, y el watermark que los SP leen es
`MAX(FECHA_HORA_FIN)` de esa misma tabla (`Novedad.sql:242-247`): se
autodestruye, devuelve NULL y **toda corrida del AS-IS es FULL**. Ademas
`140.BTQ` declara `FncUpdate_LogTD` (`:47-61`) y **no la llama** (`:853-858`).
`nov_control` se construye sobre el patron de `unif_control`, que si funciona.

**UN FAN-OUT QUE SE PAGO Y NO HAY QUE VOLVER A PAGAR.** Derivar la clase de la
ubicacion de `v_xpm_contacto_canal` **multiplica la salida por tres**: esa
vista tiene una fila por canal y no una por ubicacion. Medido en el banco:
219.000 filas para 73.000 ids. La clase sale del tipo de la **propia**
ubicacion, nunca de un join. Y en nuestro modelo **toda fila de RPU es una
direccion**: los telefonos, celulares y correos viven en `contacto_canal`, que
es otra tabla y otro grano, de modo que portar las clases TEL, CEL y EMAIL
exige traerla con `UNION ALL` como filas adicionales.

**`bdm_stage.mock_ord_prioridad` NO LA LLENA NADIE.** Esta declarada en
`05_ddl_ordenamiento_mock.sql` y la trunca `reset_mock.sql`, pero no hay un
solo `INSERT` contra ella en los tres repos, de modo que
`v_mock_rpu_post_unificacion.orden_prioridad` es **NULL siempre**. El
Ordenamiento mock escribe en `bdm_datos.rpu_orden_prioridad`, la tabla REAL,
porque el mock reutiliza `sp_ordenamiento_consolidacion_edf`. Novedades lee de
ahi en las dos vias, y esa es la unica linea que el espejo mock no sustituye.
Defecto preexistente de esa vista, anotado y no corregido.

**Y EL PREFIJO DE LOS MOCK DEL ORDENAMIENTO ES `mock_` Y NO EL SUFIJO
`_mock`, QUE YA COSTO UNA CONSULTA VACIA.** Los control de Unificacion y
Novedades son `unif_control_mock` / `nov_control_mock` en `bdm_datos`; los del
Ordenamiento van al reves y en otro esquema: `bdm_stage.mock_ord_control` y
`mock_ord_control_etapa` (`12_ddl_ord_control.sql:48`, `:71`). **Existen y se
escriben**: `sp_ordenamiento_ejecucion_mock.sql:121` abre la corrida y `:349`
la cierra. Buscar `ord_control_mock`, no encontrarlo y concluir que el ciclo
mock no deja traza es el error que se pago: la consulta se fue a
`bdm_datos.ord_control` acotada por banda de lote y habria salido **vacia**.

Dos de esa familia **si** estan muertas, y conviene no confundirlas con la de
arriba: `mock_ord_score` (`05_ddl_ordenamiento_mock.sql:24`) y
`mock_ord_prioridad`. Nadie las escribe -- solo las trunca el reset --, porque
el mock reutiliza los SP reales de scoring y consolidacion y sus filas caen en
`bdm_datos.score_ordenamiento` y `rpu_orden_prioridad`, separadas por la banda
`id_buro_persona BETWEEN 9000000 AND 9999999`. **Una tabla mock declarada no
prueba que alguien la llene**, y la unica forma de saberlo es buscar quien le
hace `INSERT`.

**ORDEN EN LA BATERIA:** Novedades corre **despues** del Ordenamiento de cada
fase, porque la etapa 1 filtra por orden de prioridad no nulo (`:7593`). Al
reves saldria vacio por un efecto de secuencia y no por un defecto -- la misma
leccion que el ciclo GEO.

**NOVEDADES YA ESTA EN EL GATE (job DEV/DATABASE #409).** Se cumplio la
condicion que esta seccion exigia -- primero verde en Redshift real, el gate en
el commit siguiente --: el #409 cerro los quince `NOV-UB-01..15` con cero
FAILED. `sp_cert_asercion_final` tiene ya su rama `NOVEDADES` y
`run_cert_asercion_final.sql` **lo llama DOS VECES**, con `'UNIFICACION'` y con
`'NOVEDADES'`. No se cambio a `'TODO'` a proposito: eso encenderia Ordenamiento
de rebote, que es otra decision. Un FAILED en cualquier `NOV-UB` tumba el build.

**EL #412 LO CONFIRMO Y DE PASO COBRO EL PRIMER PRECIO DEL GATE.** La primera
pasada de DPLY salio entera en verde -- Unificacion `50|50|0`, Novedades
`15|14|1`, los dos `CERTIFICACION OK` -- y **la segunda tumbo el build** con
`NOV-UB-12` en FAILED. No era un defecto del port: era que `reset_mock.sql` no
borraba nada de Novedades y la segunda pasada heredaba el watermark de la
primera. Detalle y la regla que deja, en la seccion del banco.

**El criterio no se equivoco: la corrida de verdad no habia mirado la ventana.**
Es justo lo que el desglose por rama se anadio a detectar, y lo detecto el mismo
dia que entro al gate.

**Lo que NO se cambio, y es deliberado:** el `MAX(watermark_nuevo)` del
orquestador (`sp_novedades_ciclo_edf.sql:57-59`). Unificacion lee exactamente
igual (`16_sp_unificacion_ciclo.sql:162`) y esta certificada; dos procesos que
acotan por la misma columna no pueden tener dos semanticas de watermark. Y en
produccion el sintoma no existe: un FULL solo baja la frontera si el dato de
encima desaparecio, y ahi nada borra filas -- en la bateria desaparece porque el
reset borra la mutacion a proposito. Queda anotado como riesgo latente
compartido, no como trabajo abierto.

**ACTIVIDAD ECONOMICA YA ESTA CERTIFICADA: diez criterios `NOV-AE-01..10`.**
Ocho por consulta y dos en BLOQUEADO -- `NOV-AE-06` por
`V_ACTIVIDAD_ECONO_CIIU` y `NOV-AE-07` por `V_Hom_Tip_Ident_Linea`, los dos
catalogos que no se entregaron. **Entraron al gate sin tocarlo**: la rama
`NOVEDADES` de `sp_cert_asercion_final` cuenta los FAILED de **todo**
`cert_resultado_nov`, sin filtrar por bloque, de modo que un FAILED en
cualquier `NOV-AE` tumba el build desde el primer despliegue. El alcance del
tablero paso de 15 a 23 criterios y el catalogo de 32 a 41.

**Y `NOV-HIS-01` SALIO DEL CATALOGO: era una nota envejecida.** Decia
*"PRO_Novedad_Linea_Historial no esta portado"* y ese SP es justo el que
produce `MAT_INFO_ACTIVIDAD_ECONOMICA` -- la nomenclatura del legado esta
cruzada y manda el `120.TPT`, no el nombre. Los dominios no portados pasan de
siete a seis. Misma moraleja que la del grano de TEL: **una seccion que afirma
que algo falta envejece peor que el codigo.**

**LA LECCION, Y ES LA QUE VALE PARA CUALQUIER VENTANA: UN DELTA EN CERO NO
PRUEBA QUE NO HAYA CAMBIOS.** El #413 mostro `relaciones_entrada = 0` en los
dos DELTA de ACTECO y nadie lo miraba. No era un defecto del port: **toda
`fecha_reporte` del mock estaba en febrero** y el watermark es `2026-03-01`,
asi que la rama por fecha de
`fecha_reporte >= watermark OR fecha IS NULL`
(`sp_novedades_actividad_economica_edf.sql:149-151`) no tenia nada que
recoger. Antes de dar por buena una rama vacia hay que comparar el **rango del
dato** con el watermark.

**Y AL SEMBRAR UNA FECHA NUEVA, ELEGIR UN ARQUETIPO CUYO CRITERIO NO DEPENDA DE
ELLA.** Se movieron los ARQ 16..20 a `2026-04-10`, que son el **empate puro**
de la Regla 1 (`R1-08`) y deciden por numero de entidades reportantes. Cambia
el VALOR de la fecha, no el numero de filas ni el de suscriptores distintos:
`numero_entidades_reportan` no se mueve, y como las dos direcciones de cada
persona se mueven juntas, el empate de score del Ordenamiento tampoco se rompe.
Medido en el banco: Unificacion `50/50/0`, Ordenamiento `45/44/1` y
`grupos_con_empate` identicos (CEL 100 / DIR 200 / EMA 0 / TEL 0 con N=100).
**Radio de impacto cero**, que era el riesgo a descartar antes de tocar nada.

**Y EL #409 DEJO UN DEFECTO QUE EL TABLERO NO VEIA: EL WATERMARK SALIA DEL
RELOJ.** El orquestador cerraba la corrida pasando `v_fecha` como watermark
nuevo, y `v_fecha` es `CURRENT_DATE` cuando el Framework no manda FECHA. Con la
frontera en hoy y las relaciones fechadas en el pasado, el DELTA solo recogia
la rama `fecha IS NULL`: **daba PASSED sin haber mirado la ventana**, y la
mutacion de la fase 3 (fecha `2026-06-15`) era invisible.

Corregido copiando el bloque de `16_sp_unificacion_ciclo.sql:375-392`:
`MAX(fecha_relacion_persona_ubicaci)` del universo procesado, siembra en FULL,
`GREATEST` en DELTA. **La leccion vale para todo lo que acote por fecha: el
watermark sale del MAX del DATO, nunca de la fecha de ejecucion.** Y
`NOV-UB-12` ya no cuenta cambios a secas -- desglosa cuantos entran por fecha y
cuantos por fecha nula, y exige que los primeros sean > 0. Un criterio que no
separa las dos ramas deja pasar justo esto.

**LO QUE FALTA, Y ES PETICION, NO CODIGO.** Las cuatro columnas del contrato
GEO sin pinar (`BARRIO`, `ESTRATO`, `LOCALIDAD`, `CODIGO_POSTAL`) y el reexport
de `V_Geografia` y `V_Cod_Entrega_Dato`, que **llegaron truncados a 1000 filas
exactas**. Detalle en `docs/PETICION_CATALOGOS_NOVEDADES.md`.

**Y DE LOS CATALOGOS QUEDAN CUATRO COLUMNAS, NO CINCO: `TIPO_IDENTIFICACION`
SE PUEBLA DESDE EL 2026-10-21.** Esta linea decia "nueve catalogos" y listaba
esa columna entre las que salen NULL; es falso, su catalogo llego y el join
esta vivo en `sp_novedades_ubicacion_edf.sql:558-560`.

**Y LAS CUATRO QUE QUEDAN NO SE PIDEN AL MISMO DUENO, QUE ES LO QUE HACIA LA
PETICION INEJECUTABLE (2026-12-13).** El bloqueo no es el catalogo: es la
**llave** con la que el legado lo une, y tres de las cuatro no tienen llave.

| Columna | Que falta | Llave | Basta un volcado? | Dueno |
|---|---|---|---|---|
| `tipo` | `V_Hom_TipoUbic_Dir_Linea` | `Descripcion_Tipo_Ubicacion_Dir`, **texto, ya lo tenemos** (`Novedad.sql:8279`) | **SI** | catalogos |
| `zona` | `V_ZONA_UBICACION` + `V_Hom_Zona_Linea` | `cod_dw_zona_ubicacion` (`:7683`), **no existe en los tres paquetes** | **NO** | **EDF** |
| `indicativo` | `V_TELEFONO_FIJO` | `cod_dw_telefono` (`:7968`), en NULL (`sp_novedades_ubicacion_edf.sql:605`) | **NO** | **EDF** |
| `tipo_cuenta` | `V_TIPO_CORREO` + `V_DIRECCION_ELECTRONICA` | `cod_dw_direccion_electronica` (`:8172`), en NULL (`:606`) | **NO** | **EDF** |

**DOS DE LOS CINCO OBJETOS NO SON CATALOGOS DE DOMINIO: SON RELACIONES DE
DATO.** `V_TELEFONO_FIJO` se une por `COD_DW_TELEFONO` y
`V_DIRECCION_ELECTRONICA` por `COD_DW_UBIC` -- una fila por telefono y una por
ubicacion, no un dominio de codigos --, de modo que **pedirlas como volcado CSV
es pedirlas a quien no puede darlas**, y aun entregadas no servirian sin la
llave. Son la `DIVERGENCIA 4` que el propio SP ya declara (`:24`, `:508`).

**La consecuencia: `zona`, `indicativo` y `tipo_cuenta` estan en NULL por
DISENO, no por un catalogo pendiente**, y asi hay que decirlo en el tablero.
El reparto en dos peticiones esta en `docs/PETICION_CATALOGOS_NOVEDADES.md`,
seccion 1b.

**Y DE LOS NUEVE OBJETOS NO TENEMOS NI UNA EVIDENCIA DE QUE EXISTAN, DE MODO
QUE LA PETICION A NO ES UN VOLCADO SINO UNA CONFIRMACION.** Lo unico que
sabemos es que una linea de `Novedad.sql` los nombra en un `LEFT JOIN`. Medido
en las cuatro fuentes que hay:

| Fuente | Hallados |
|---|---|
| los 21 CSV de `docs/legado_teradata/reconocer/catalogos/` | **0 de 9** (si esta `V_Hom_Tip_Ident_Linea`, el que llego) |
| `docs/edf_views/catalogos_collibra_2026-10-21.csv`, 308 filas | **0 de 9** |
| `docs/edf_views/svv_all_tables_2026-10-20.csv`, catalogo de DEV | **0 de 9** |
| `grep` de `CREATE VIEW` en todo `legado_teradata/` | **0**: ningun DDL |

**Y ni el esquema conocemos**: el legado los cualifica con `'||P_BDVISTA||'`,
un PARAMETRO del SP (`Novedad.sql:7683`, `:7968`, `:8172`, `:8278-8279`).

**LA REGLA QUE QUEDA: un nombre citado en un SP no prueba que el objeto
exista.** Es la hermana de "un inventario no es una medicion", un escalon mas
abajo: aqui ni inventario hay, hay una cita. Se pide en este orden -- existe?,
en que base?, con que columnas? -- y solo entonces las filas. Detalle en la
seccion 1c de la peticion.

**Y UNO DE LOS CINCO YA LLEGO Y NO BASTA: `V_ACTIVIDAD_ECONO_CIIU` VIENE SIN LA
COLUMNA QUE HACE UNICA SU LLAVE (2026-12-13).** Entregado y guardado en
`docs/legado_teradata/reconocer/catalogos/REC_VISTA - V_Actividad_Econo_CIIU.csv`,
1.971 filas y tres columnas. Medido sobre el archivo:

| Medida | Valor |
|---|---|
| `Cod_DW_Act_Econo_CIIU` | 1.971 distintos, cero repetidos |
| `Cod_Act_Econo_CIIU_Fte`, **la unica llave que tenemos** | **916 distintos**: 843 codigos con mas de una fila |
| de esos 843 | 602 repiten descripcion, **241 traen descripciones DISTINTAS** |
| el prefijo `(*)` como desempate | **no sirve: 0 de 843** |

**El join del legado va por `COD_DW_ACT_ECONO_CIIU`, el surrogate del DWH, y
nosotros no lo tenemos**: el insumo trae `cod_act_econo_ciiu_fte`
(`sp_novedades_actividad_economica_edf.sql:149`). Unir por ahi multiplicaria
hasta x3 y en 241 grupos el valor dependeria de que fila gane.

**Falta `VERSION_CODIFICACION_CIIU`**, que es con la que el legado desempata
(`Novedad.sql:3185`, `:3198`, `:3358`) y la que poblaria `version` (`:151`). Con
ella `NOV-AE-06` cierra y las dos columnas se pueblan; sin ella no se cablea --
un desempate inventado seria una divergencia disfrazada de criterio cumplido,
igual que `F3-09` y `F3-10`.

**LA REGLA QUE QUEDA: un catalogo entregado no esta entregado hasta que su LLAVE
es unica contra la columna que de verdad tenemos**, y eso se mide con `COUNT(*)`
contra `COUNT(DISTINCT llave)` sobre el propio archivo, antes de escribir una
linea de DDL. Van CUATRO de los nueve resueltos a medias por la llave y no por
el dato.

**Y EN CONFLUENCE NO HAY NI UNA MENCION DE LOS CINCO NOMBRES: seis CQL el
2026-12-13.** El unico rastro es un adjunto de 2019
(`Requerimiento_NuevoReconocer_CU3.docx`, espacio `SPEPRO`, pagina 345243921);
los demas aciertos son homonimos -- `TELEFONO_FIJO` como columna de un archivo
plano de CIREX. **La leccion ya escrita, por si alguien repite la busqueda: una
sola CQL no mide el universo**, y un nombre que aparece en un documento no
prueba que exista el dato.

**PERO BUSCAR POR EL TERMINO DE NEGOCIO Y NO POR EL NOMBRE DE LA VISTA SI
ENCONTRO ALGO, Y CAMBIA DOS DE LAS CUATRO COLUMNAS: `zona` SE CALCULA DEL DANE
Y `estrato` SALE DE LA CARTOGRAFIA.** La pagina es
`Documentacion HDC + Reconocer` (espacio `CCH`, 603075232, 2026-12-08), que
documenta campo por campo lo que el consumidor VE en el informe de HDC Ley
producto 64:

| Campo del informe | Como lo obtiene, segun esa pagina |
|---|---|
| **Zona** (seccion 3.5) | *"BDLDI3 calcula el codigo U/R a partir del DANE normalizado"*, y el helper cambia `U` por `URB` y `R` por `RUR`. **Ningun catalogo** |
| **Estrato** (seccion 3.3) | *"la etapa host busca el dato en la coincidencia cartografica"* y *"no aplica un catalogo"*. Es ArcGIS, o sea el contrato GEO |
| Tipo (seccion 3.4) | tres banderas booleanas -- residencia, laboral, correspondencia -- que componen `RES - LAB - CRR`. Tampoco es catalogo |

**Y LA LLAVE DEL CALCULO YA LA RECIBIMOS, MEDIDA EN NUESTRO PROPIO CODIGO:**
`24_ddl_catalogo_divipola_cabecera.sql:13` dice *"Solo cabeceras: codigo de 8
digitos terminado en 000"*, y su siembra lo confirma -- `5001000` es Medellin
cabecera. La regla del host es exactamente esa: **termina en `000` -> urbano,
si no -> rural**. De modo que `V_ZONA_UBICACION`, `V_Hom_Zona_Linea` y la
llave `cod_dw_zona_ubicacion` **salen de la lista de lo que hay que pedir**.

**PERO SERIA DIVERGENCIA NUESTRA, NO PARIDAD, Y ASI HAY QUE ESCRIBIRLO.** El
legado de Novedades **no** calcula nada: une por catalogo
(`Novedad.sql:7671-7672`, `:7683`), y un `grep` de `URB`/`RUR` en los 406 KB de
ese archivo da **cero**. El calculo por DANE es de OTRO componente -- el host
del HDC --, igual de legitimo para el negocio y distinto del AS-IS que portamos:
misma clase que la herencia de geografia de la tanda B.

**Y `V_Tipo_Via` SE CAE POR OTRO MOTIVO, MAS FUERTE: SU COLUMNA NO LLEGA A
NINGUNA MAT.** Se une en `Novedad.sql:8280` y SI proyecta
`h4.Descripcion_Tipo_Via` (`:8265`) -- esa parte la lei mal una vez --, pero
solo dentro de `Vstg_Reconocer_Info_Ubic_Agrupa_Delta`. El `130.TPT:354`, que
es el que carga las `MAT_*`, lee de la vista **no**-Delta, y ahi `tipo_via` da
**cero** ocurrencias; en el `130.TPT` entero, cero; en los tres paquetes
nuestros, cero. La `_Delta` existe para comparar contra las copias `BK_*`. De
modo que **ni se pide ni falta**: `mat_ubicacion_agregada` no declara esa
columna porque el contrato no la lleva.

**Y FALTA UNA MEDICION QUE PUEDE TUMBAR LO DE ZONA, de modo que hoy es
hipotesis:**
`cod_dw_ciudad` es INTEGER, asi que Medellin viaja como `5001000` -- se pierde
el cero de cabeza y los tres ultimos digitos no se alteran, con lo que la regla
aguanta --, **pero un DANE de CINCO digitos (solo municipio, sin centro
poblado) no tiene que leer**. Antes de cablear hay que contar en DEV cuantos
`codigo_dane` traen 7-8 digitos y cuantos 5. Sin ese numero, cablearlo es
suponer.

**Y DE LAS SIETE COLUMNAS BLOQUEADAS DE UBICACION, CUATRO SE DESBLOQUEAN SIN
PEDIRLE NADA A NADIE (2026-12-13).** La peticion a EDF y a catalogos se habia
redactado sobre la premisa de que faltaba dato. Medido, de las siete solo DOS
dependen de un tercero:

| Columna | Estado tras medir | De donde sale |
|---|---|---|
| `indicativo` | **CABLEADA** (pgm `ea31b1e`) | del propio numero: 10 digitos `60X` |
| `barrio` | **CABLEADA** (strct `9acd63d`) | `contactinformations.val.contactneighborhood` |
| `codigo_postal` | **CABLEADA con guarda**, hoy da ~0 | `contactinformations.val.contactzipcode` |
| `estrato` | **CABLEADA**, y su fuente buena es GEO | `xpm_location."location.val.stratum"` |
| `zona` | se CALCULA del DANE, no es catalogo | seria divergencia nuestra |
| `localidad` | **CABLEADA**: se llama `contactburroughs` | `contactinformations.val.contactburroughs` |
| `tipo` | **si** es catalogo y se le pide a John | llave de TEXTO, ya la tenemos: basta el CSV |
| `tipo_cuenta` | **NULL POR DISENO, decision cerrada** | el join va por un surrogate del DWH |

**LAS TRES DE EDF ESTABAN A UN `SELECT` DE DISTANCIA Y NADIE LAS HABIA
BUSCADO.** Las dos primeras cuelgan de `ci` y el estrato de `loc`, que **ya
estaban en el `FROM`** de `v_xpm_contacto_direccion`: cero joins nuevos, cero
coste de plan. Lo unico que hubo que hacer fue mirar
`docs/edf_views/svv_all_columns_2026-10-20.csv`, que lleva en el repo desde
octubre. **Los 14 `accounttype` que salen en esa busqueda son cuentas
FINANCIERAS y no sirven para `tipo_cuenta`**, que el legado toma de
`V_TIPO_CORREO` por `cod_dw_direccion_electronica`: no confundirlos.

**Y `localidad` CAYO UNA HORA DESPUES, QUE ES LA QUINTA COLUMNA Y LA LECCION
MAS BARATA DE TODAS: SE LLAMA `contactburroughs`.** Esta misma tabla decia
"no existe en edf_views, cero coincidencias de localidad / locality / comuna",
y era FALSO: el nombre es el ingles **borough**. Aparecio sola al LISTAR las 27
columnas de `xpm_location_val_contactinformations`, que es lo que una busqueda
por palabra nunca iba a hacer. El dato no admite lectura alternativa -- Suba,
Kennedy, Engativa, Usaquen, Chapinero, Bosa, Puente Aranda, Fontibon, Ciudad
Bolivar, Santa Fe, Los Martires, Rafael Uribe: **son las localidades de Bogota,
literalmente** --, 53.156 con valor menos 16.987 `Sin Dato` = **36.169 reales
(3,4%)** en 27 distintos.

**OJO AL GRANO: entre esos 27 se cuelan CIUDADES** (`Cali`, 5.761 filas), de
modo que la columna mezcla granos en el origen. Se porta tal cual -- el
contrato pide el texto reportado, y filtrar por una lista de localidades seria
inventar un catalogo que el legado no tiene.

**Y LA OTRA HIPOTESIS DEL MISMO LISTADO MURIO MEDIDA, que es como se cierran:**
`contacttype` parecia un sustituto de `tipo_cuenta` porque los correos viven en
esa misma tabla y cada uno trae el suyo. Medido sobre las filas con `@`: vale
**`10` en el 99,95%** (195.643 de 195.744), que es un codigo de CANAL y no un
tipo de correo. No sirve.

**LA REGLA QUE QUEDA, Y ES LA HERMANA DE LA DE CONFLUENCE: una busqueda por
PALABRA no mide el universo de un catalogo de columnas.** Lo que lo mide es
listar las columnas de la tabla. Alli lo que encontro la pagina fue buscar por
el termino de NEGOCIO en vez de por el nombre de la vista; aqui, listar en vez
de buscar. Van dos veces en el mismo dia con la misma forma.

**Y `tipo_cuenta` SE CIERRA COMO DECISION, NO COMO PENDIENTE (2026-12-13,
usuario: *"edf no tiene como publicarla, supongo que debemos seguir dejando en
null"*).** Esta bitacora decia que la llave era `cod_dw_direccion_electronica`
y **era falso**: son DOS saltos y el primero va por `COD_DW_UBIC`
(`Novedad.sql:8170-8173`).

```
TMP_UBICA_ETAPA_6.COD_DW_UBIC
  -> V_DIRECCION_ELECTRONICA  por COD_DW_UBIC        -> COD_DW_TIPO_CORREO
    -> V_TIPO_CORREO          por COD_DW_TIPO_CORREO -> DESCRIPCION_TIPO_CORREO
```

**Eso cambia el diagnostico y no el resultado.** `COD_DW_UBIC` si existe en
nuestro modelo, pero el nuestro es un **hash propio** --
`FNV_HASH(texto estandarizado || '|' || DANE)` -- y no el surrogate del DWH de
Teradata: aunque EDF publicara `V_DIRECCION_ELECTRONICA` tal cual, sus llaves
no casarian. **Es el mismo bloqueo que `COD_DW_ACT_ECONO_CIIU`**, y van dos.

| Lo que se pedia | Por que no sirve |
|---|---|
| el CSV de `V_TIPO_CORREO` a catalogos | sin el primer salto no hay codigo que traducir |
| `V_DIRECCION_ELECTRONICA` a EDF | es relacion de dato, y su `COD_DW_UBIC` es de Teradata |

**LO UNICO QUE LO DESBLOQUEARIA es que EDF publique el tipo del correo COLGADO
DEL CONTACTO, por `(id, index)`** -- la llave que SI compartimos, exactamente
como ya hace con `contacttype`. Mientras tanto la columna sale NULL **por
diseno**, igual que las cinco que el legado deja en blanco y que `NOV-UB-09`
verifica que SIGAN en blanco: no se vuelve a abrir como si fuera un defecto.

**Y LA PRUEBA DE QUE NO HABIA SUSTITUTO ESTA MEDIDA, no supuesta:** de las
**1.071** columnas del catalogo de DEV, **57** llevan `type`/`tipo` y ninguna es
el tipo de un correo -- las de cuenta son financieras (`accounttype`,
`subaccounttype`, `typeofcredit`). El unico candidato plausible murio igual: el
`contacttype` de las filas con `@` vale **10 en el 99,95%** (195.643 de
195.744), que es un codigo de CANAL. Y `standardizedtipo`, que sonaba a `tipo`,
resulto ser la FORMA de la direccion -- `VIA` 289.107, `DESCRIPTIVE` 36.654,
`UNDETERMINED` 15.172, `RURAL` 10.997, `MANZANA` 4.061 --, que es otro dominio.

**CON ESO EL PENDIENTE DE UBICACION SE QUEDA EN UNA SOLA COSA: el CSV de
`V_Hom_TipoUbic_Dir_Linea` a John**, que es ademas el unico de los nueve
objetos que un volcado resuelve de verdad, porque su llave es TEXTO
(`Descripcion_Tipo_Ubicacion_Dir`, `Novedad.sql:8279`) y ya la tenemos.

### LA REGLA QUE QUEDA: LA COBERTURA DE DEV NO DECIDE SI UNA COLUMNA SE CABLEA. DECIDE LA GUARDA DE FORMA

**Fue el usuario quien lo puso en su sitio** -- *"es posible que se vea asi por
ser datos de dev, en produccion seguramente si estan poblados"* --, y tiene
razon: DEV es una muestra y PDN sera otra. De modo que medir la cobertura y
decidir con ella es construir sobre arena.

**Lo que NO cambia con el volumen es la FORMA del valor**, y esa si se puede
guardar hoy:

| Columna | Guarda | DEV |
|---|---|---|
| `barrio` | descarta `''`, `Sin Dato`, `NO DETERMINADO` | 79.146 con valor, 18.725 centinelas -> **60.421 reales (5,7%)** |
| `codigo_postal` | **seis digitos exactos** | 52.290 con valor -> **~0 pasan** |
| `estrato` | `1..6` sin el cero de cabeza | 1.534 con valor, 823 son `'00'` -> **711 (0,05%)** |

Lo que no pasa la guarda queda en NULL, que es **exactamente lo que habia**:
cero regresion, y si PDN trae mas dato entra solo sin tocar una linea.

**Y EL CODIGO POSTAL DE EDF NO ES UN CODIGO POSTAL, LO TRAIGA EL AMBIENTE QUE
LO TRAIGA.** El postal colombiano son **SEIS** digitos (Bogota `110111`) y los
valores de DEV son `25754`, `25290`, `25175`, `25899`, `25126` -- **cinco
digitos que empiezan por 25, que es el DANE de Cundinamarca** -- mas 12.329
`00000` y cosas de 4, 3 y 2 digitos. Eso no se arregla con volumen: es otro
dominio metido en la columna equivocada. **Poblar la columna del contrato con
un DANE es peor que dejarla vacia**, que es la misma leccion que mato el plan B
del indicativo.

**LAS TRES VAN SOLO PARA LA DIRECCION, Y ESO NO ES PRECAUCION SINO EL DEFECTO
DE ESTA MANANA.** Las tres agrupan en un grano de la agregada que **no** esta
en la llave de siete del cargador -- `barrio` en
`sp_novedades_ubi_agregada_edf.sql:324`, `estrato` en `a9` (`:305-307`),
`codigo_postal` en `a11` (`:342-344`) --, de modo que heredarlas a un canal
reabre los **11.432 duplicados** que `a9`/`a11` acababan de costar: un telefono
cuelga de VARIAS direcciones y cada una trae su barrio. Llevan el mismo
`CASE WHEN canal_contacto IS NULL` que latitud y longitud, en la misma
sentencia.

**QUEDA ABIERTO Y ANOTADO, NO OLVIDADO:** la fuente del legado para `barrio` y
`estrato` es el contrato GEO, y `bdm_datos.geo_atributos` **ya declara las dos**
(`03_ddl_geo.sql:76-77`). Lo correcto aguas abajo es `COALESCE` con GEO
delante. No se hizo en este commit porque la subconsulta `g` de
`v_xpm_ubicacion_estandarizada` filtra por coordenada no nula, y ampliar ese
`WHERE` cambiaria que fila gana su `ROW_NUMBER` -- o sea latitud y longitud,
que estan certificadas.

### El indicativo: sale del propio numero, y el plan B se midio antes de descartarlo

**NO ERA UN CATALOGO QUE FALTARA: desde 2022 el fijo colombiano son 10 digitos,
`60X` mas siete, de modo que el codigo de area YA VIAJA DENTRO.** La columna
llevaba meses en NULL esperando `V_TELEFONO_FIJO`, cuya llave
(`cod_dw_telefono`) no existe en edf_views y por tanto no iba a llegar nunca.
Medido en DEV sobre las 20.522 filas TEL:

| Forma | Filas | |
|---|---|---|
| 7 digitos, el formato anterior a 2022 | **16.364** | 79,7%, siguen en NULL |
| **10 digitos `60X`** | **3.399** | **16,6%, se pueblan** |
| resto de formas | 759 | 3,7% |

Y los **seis** indicativos que salen son reales y correctos, **sin un solo
prefijo accidental**: 605 Caribe, 601 Bogota, 604 Antioquia, 606 Eje cafetero,
602 Valle, 607 Santanderes.

**EL PLAN B SE MIDIO Y SE DESCARTO, que es lo que vale mas que el resultado.**
Un mapa departamento -> indicativo cubria **619 de 16.858 filas, el 3,7%**,
porque **el `departamento` de una fila TEL es el de la DIRECCION que la tanda B
le hereda, no el del telefono**: Bogota sale con CINCO indicativos distintos y
Atlantico con DOS. Le habria puesto `605` a un fijo de Bogota reportado en una
direccion de Barranquilla, que es un caso **normal**. **Peor que NULL.** El
legado lo resuelve con `V_TELEFONO_FIJO.COD_AREA`, que es el area DEL TELEFONO
(`Novedad.sql:7968`), y esa es justo la llave que no tenemos.

**Y NO LLEVA CAST A ENTERO**, de modo que la familia D-DEMO-01 no aplica:
`LEFT()` sobre texto no puede desbordar y `LEN` tampoco. La guarda de longitud
elige la rama, no protege un cast.


**~~UN RIESGO HEREDADO QUE TOCA LO YA DESPLEGADO~~ CERRADO (2026-10-23).** Esta
nota decia que nuestras vistas asignaban `cod_dw_persona_ubic = ci.id` y que eso
colapsaba datos de contacto, porque `id` no es unico por fila en
`xpm_location_val_contactinformations` (568.657 filas contra 142.067 `id`
distintos, ~4:1), y pedia derivar la llave de `(id, index)`. **Ya esta hecho**:
`02_vistas_insumo_edf_views.sql:77` y `:507` la derivan de
`FNV_HASH(id || ':' || index)`. La nota sobrevivio al arreglo y llego a ser el
"riesgo numero uno de produccion" de una conversacion entera sin serlo.
**Moraleja, la de siempre: antes de abrir trabajo a partir de una nota, leer el
codigo.**

## La via REAL: cinco de siete dominios, y lo que el mock no puede ver

**PRIMER DATO REAL EN LAS TABLAS DOMINIO (job DEV/DATABASE #477).** Cuatro de
las siete se poblaron desde el datashare, y es el avance contra la meta:

| Dominio | Filas reales |
|---|---|
| `mat_info_actividad_economica` | **124.263** (58.512 personas) |
| `mat_info_ubicacion` | **60.452** (55.259 personas) |
| `mat_info_contactabilidad` | **60.452** |
| `mat_ubicacion_agregada` | **59.282** |
| `mat_info_basica` | **58.878** (58.878 personas), desde el #491 |

**LAS OTRAS DOS SALEN EN 0 POR DOS CAUSAS DISTINTAS, Y NINGUNA ES EFECTO DE
SECUENCIA.** Esta nota decia que `movilidad` y `punto_interes` "corren detras";
es falso, y el #491 lo desmiente: los otros cinco dominios ya estaban poblados
cuando ellas corrieron. Leidos los dos SP (2026-10-26):

| Dominio | Causa | Cita |
|---|---|---|
| ~~`mat_info_punto_interes`~~ **CERRADO 2026-12-12: 223.587 filas** | arranca `FROM bdm_datos.geo_distancias`, que solo escribe el COPY de la respuesta de ArcGIS. Estuvo en cero hasta que hubo respuesta que cargar; ver la seccion del ciclo GEO con dato real | `sp_novedades_punto_interes_edf.sql:117` |
| `mat_info_movilidad` | es un **delta contra una foto anterior**, y en una primera corrida no hay foto: *"una persona vista por primera vez no se mudo"*. Es `INNER JOIN` a proposito | `sp_novedades_movilidad_edf.sql:139-142`, comentario en `:122` |

**Y MOVILIDAD ESTA MEDIDA Y CERRADA.** `nov_movilidad_foto` -- la tabla interna
de apoyo, que nadie trunca en la via real: el reset solo toca el gemelo `_mock`
(`reset_mock.sql:139`) -- quedo sembrada con **60.452 filas**, el mismo numero
que `mat_info_ubicacion`. El SP recorrio el universo entero y guardo el estado;
lo unico que no habia era contra que comparar. Que traiga 60.452 y no ~120.000
prueba ademas que la segunda pasada de DPLY inserto **cero**: el paso 5 es
idempotente. **No se llenara con mas corridas sobre el mismo dato: necesita un
cambio real en origen** -- direccion, ciudad, codigo DANE o estrato.

**Y MOSAIC NO TIENE NADA QUE VER**, por si alguien lo relaciona con ese cero:
`PRO_Novedad_Linea_Indic_Movilidad` es `Novedad.sql:1508-2165` y ahi hay **cero**
ocurrencias de `mosaic`; las 28 del archivo caen todas en `Info_Basica`
(`:2166-3920`) y en su propio SP (`:3921`). En nuestro port `mosaic_id` solo
aparece en `sp_novedades_info_basica_{edf,mock}.sql`.

*(En el #477 eran tres: la quinta era `info_basica`, que abortaba por ancho de
columna.)*

**EL ANCHO DE COLUMNA ES UN DEFECTO QUE SOLO EL DATO REAL REVELA**, y tumbo el
build:

```
XX000: Value too long for type character varying(200)
```

Un `bestname.fullname` de mas de 200 caracteres contra
`mat_info_basica.nombre_completo`. **El ancho no estaba mal**: lo fija el legado
(`P0035_Extractor_Novedades_130.TPT:97`, `IN_NOMBRE_COMPLETO VARCHAR(200)`). Lo
que faltaba era acotar el valor, porque en EDF ese campo no tiene tope y el mock
siembra nombres cortos por construccion.

**Y NO ERA UNA COLUMNA: ERAN ONCE DE LA MISMA CLASE.** Solo fallo la primera
porque el motor para en el primer error -- **la misma leccion que ya se pago con
el enmascaramiento, y en el mismo mes**. Acotadas las once de una vez en
`v_xpm_persona_basica`.

**VA CON `CAST` Y NO CON `LEFT`, y la diferencia no es de estilo:** `VARCHAR(n)`
en Redshift son **n BYTES** y `LEFT()` corta **CARACTERES**, de modo que 200
caracteres acentuados son hasta 400 bytes y volverian a desbordar. El `CAST`
explicito al ancho de la columna es ademas lo que la documentacion de Redshift
da como forma de conservar los caracteres de cabeza; Redshift **no** trunca solo
al insertar.

**SE TRUNCA Y NO SE ENSANCHA LA COLUMNA (decision del usuario, 2026-10-23):** el
ancho es el del legado y el Batch de salida recorta a `CHAR(100)` aguas abajo
(`P0033_BATCH2_EXPORTPLANO_111.BTQ:1141`), asi que nada que llegue al consumidor
se pierde. Y si alguna vez se decide ensanchar, **hay que hacerlo con `ALTER`**:
`CREATE TABLE IF NOT EXISTS` sobre una tabla ya creada en DEV no cambia un ancho.

**UNA DE LAS ONCE NO ERA DE EDF, ERA NUESTRA.** `tipo_identificacion` se
casteaba a `VARCHAR(100)` en la vista y la tabla la declara `VARCHAR(30)`
(`37_ddl_nov_info_basica.sql`). Habria dado el mismo `XX000` sin que EDF tuviera
nada que ver. **Cuando una vista declara un ancho, tiene que ser el de su tabla.**

**Y GEO NO EXPORTABA NUNCA EN LA VIA REAL, EN SILENCIO.** Los dos `EXISTS`
correlacionados de `sp_geo_exportar_insumo.sql` correlacionan contra
`v_xpm_ubicacion_estandarizada`, que es vista del datashare, y Redshift los
rechaza con `XX000: This type of correlated subquery pattern is not supported`.
**No tumbaba el build porque GEO no es bloqueante y el ciclo captura la
excepcion**, de modo que el sintoma era peor que un fallo: ningun Lote salia y
nadie se enteraba. El espejo mock no fallaba porque alli la fuente es una tabla
de `bdm_stage`.

**LA LECCION DE METODO, QUE ES LA QUE VALE:** este es el **mismo** defecto del
job #458, y seguia vivo porque entonces se arreglo **donde fallo** en vez de
barrer el paquete buscando el patron. Un fallo con nombre propio -- una
subconsulta correlacionada, un ancho de columna, una palabra reservada -- **no es
un incidente: es una clase**. El arreglo se busca en todo el paquete el mismo
dia, no cuando vuelva a saltar.

**UN FALLO QUE NO TUMBA EL BUILD ES PEOR QUE UNO QUE SI**, y aqui hay dos
ejemplos en la misma corrida. Lo que se traga una excepcion -- GEO por decision
de negocio -- necesita que alguien mire el conteo, porque el verde no lo dice.

**EL `deploy.par` DE dt YA NO CORRE LA BATERIA MOCK: SE QUEDO EN UNA SOLA
ENTRADA (2026-11-20, decision del usuario).** Pasa de **17 a 1**:
`run_reconocer_e2e_real_full.sql`, la cadena real en FULL. Salen las tres
migraciones y las trece del mock -- `reset_mock`, las cuatro semillas, la
bateria, la convergencia, el ciclo GEO mock, las cuatro validaciones y
`run_cert_asercion_final`.

**Y ESO APAGA EL GATE EN TODOS LOS AMBIENTES, QUE ES EL PRECIO ASUMIDO.** Un
FAILED de un criterio ya **no tumba el build** en DEV ni en QA, porque el
evaluador y la asercion final ya no se invocan desde el despliegue. El
expediente de certificacion deja de generarse solo: hay que correr esos
archivos **a mano** desde `SQL/`, que siguen todos ahi.

**Lo que esto invalida de las frases de mas abajo**, y conviene leerlo antes de
creerlas: `reset_mock.sql` ya **no** es el archivo 2 de `deploy.par`, la via
real ya **no** esta en el puesto 4 -- es la unica --, y
`run_cert_asercion_final.sql` ya **no** se llama dos veces por despliegue. El
motivo de que la via real fuera delante del mock desaparece con el mock.

**Y LA VIA REAL CORRE AHORA LA PRIMERA (2026-10-23, decision del usuario).**
`run_reconocer_e2e_real_full.sql` pasa del puesto **17 al 4** de `deploy.par`,
justo detras de las tres migraciones y delante de `reset_mock.sql`. Antes un
fallo del dato real tardaba 45 minutos de bateria mock en aparecer, y el
pipeline corre el DPLY **dos veces**.

**ES SEGURO, Y ESTA MEDIDO, NO SUPUESTO:** `reset_mock.sql` no trunca **ni una**
tabla de las que produce la via real -- ni las siete `mat_*`, ni
`unificacion_direccion`, ni `rpu_orden_prioridad`, ni los tres control. Y los
dos diccionarios viven en esquemas distintos: el real lee
`bdm_datos.diccionario_complementos` / `diccionario_via` y el mock escribe los
de `bdm_stage`, que son los unicos que el reset toca.

**LO QUE SI CAMBIA, Y ES EL PRECIO ASUMIDO:** cuando la via real falle, la
bateria mock y el gate **no llegan a correr**, de modo que ese build no produce
evidencia de QA. Es justo el intercambio que se busca -- enterarse en minutos y
no en tres cuartos de hora --, pero conviene no confundir un build rojo por la
via real con una regresion del mock.

**Y un efecto menor de orden:** `stg_nov_ubica_etapa_9` y `_2` quedan truncadas
por el reset DESPUES de la corrida real, asi que ya no se pueden inspeccionar al
acabar el build. Las siete `mat_*`, que son el entregable, no se tocan.

**EL #484 CERRO LOS DOS ARREGLOS Y DESTAPO UN TERCERO.** El ancho funciono --
`mat_info_basica` paso de 0 a **1.194.682 filas** y las SIETE etapas salieron
`completado` -- y GEO dejo de fallar por SQL: ahora muere en el `UNLOAD` con
`UnauthorizedException: role rcncr-batch-redshift-geo is not associated to
cluster`, que no bloquea. *(Esa frase decia "el bloqueo de permisos ya
documentado", como si fuera uno solo. El 2026-10-27 se midio que el bucket
tampoco existia: ver la seccion del ciclo GEO.)*

**PERO INFO BASICA TRAIA UN UNIVERSO QUE EL LEGADO NO TRAE, Y SE VEIA EN EL
CONTEO:**

| Dominio | Personas |
|---|---|
| Ubicacion, Ubicacion agregada, Contactabilidad | **55.259** |
| **Info basica** | **1.194.682** |

Veinte veces mas, y de esos 1,19 M **solo ~120.000 traian nombre o documento**:
mas de un millon de filas con un id y poco mas. La causa estaba en una linea --
`v_xpm_persona_basica` arrancaba de `xpm` entero en vez de la RPU.

**EL LEGADO NO HACE ESO** (regla 4): `TMP_FLAG_OP_I_INBAS` se construye
`FROM <BDDATOS>.RELACION_PERSONA_UBICACION RPU` (`Novedad.sql:2266-2267`), que
es exactamente el universo de los otros tres dominios. Corregido con un
`INNER JOIN` contra un `SELECT DISTINCT` de la RPU -- nunca un `EXISTS`
correlacionado, que contra una vista del datashare Redshift rechaza.

**Y LO QUE MAS DEBERIA INQUIETAR: EL ESPEJO MOCK YA LO HACIA BIEN.**
`v_mock_persona_basica` arranca de `v_mock_relacion_persona_ubicacion` desde
siempre, de modo que **la bateria mock no podia ver este defecto ni en
principio**: el real y su espejo divergian justo en la linea que define el
universo. **La paridad real<->mock no es solo de columnas: es tambien del FROM.**

**UNA LECTURA DEL #484 QUE PARECIA DEFECTO Y ERA UNA MEDIDA ENVEJECIDA.**
`en_las_tres_bloqueadas` dio 121.774 donde debia dar 0, y la culpa era de la
medida: contaba `tipo_identificacion` entre las bloqueadas y esa columna **se
puebla** desde que llego su catalogo el 2026-10-21. Las bloqueadas de verdad
son DOS -- `pagina_web`, que no existe en EDF, y `mosaic_id`, fuera por decision
legal. Renombrada a `en_las_dos_bloqueadas`, con `con_tipo_ident` aparte.
**Tercera nota envejecida en dos dias**; el patron ya no es anecdota.

**EL #491 CERRO LOS DOS ARREGLOS EN REDSHIFT REAL Y EN LAS DOS PASADAS DE DPLY.**
Que es la unica forma de darlos por cerrados, porque el pipeline corre el DPLY
dos veces y lo que una pasada escribe sobrevive a la otra:

| Medida | #484 | #491 |
|---|---|---|
| `mat_info_basica` | 1.194.682 filas / 1.194.682 personas | **58.878 / 58.878** |
| `con_nombre` | ~120.000 | **57.570** (98%) |
| `con_documento` | ~120.000 | **58.878** (100%) |
| genero en blanco | 1.157.535 | **21.863** |
| `en_las_tres/dos_bloqueadas` | 121.774 | **0**, con `con_tipo_ident` = 58.878 aparte |

Las SIETE etapas `completado` en las dos pasadas; la segunda entra como
`corrida 2` con watermark `2026-09-30 -> 2026-09-30` y `ubi_agregada`
`filas_altas = 0`, que es el UPSERT siendo idempotente. Los dos
`CERTIFICACION OK`, `DDL_1 vs DDL_2` sin diferencias, `Rollback de prueba
exitoso para 'struct'` y `Finished: SUCCESS`. Y el mock intacto en las dos
pasadas -- Unificacion `50/50/0`, Ordenamiento `45/44/1`, Novedades `26/25/1`,
convergencia `CA-C01..CA-C08` con checksums identicos --: **radio de impacto
cero**, que era lo que habia que descartar.

**Y EL NUMERO QUE YO ESPERABA ESTABA MAL: SON 58.878 Y NO 55.259.** Dije que
Info basica debia aterrizar en las 55.259 de los otros tres dominios y
aterrizo en 58.878. **La diferencia de 3.619 es correcta, no un residuo del
defecto:** el legado arranca Info basica de la RPU **entera**
(`Novedad.sql:2266-2267`), mientras Ubicacion, Ubicacion agregada y
Contactabilidad filtran ademas por no bloqueada, no unificada y orden de
prioridad no nulo. Copie el numero del dominio de al lado en vez de contar la
RPU sin filtrar. **Un numero esperado se deriva del legado igual que el
codigo**; tomarlo prestado del vecino es la misma clase de error que la medida
envejecida, solo que del lado del que mide.

**UNA RAMA QUE HAY QUE MEDIR, Y HOY ES HIPOTESIS Y NO DEFECTO.**
`con_fecha_exp` dio **861** de 58.878 (1,5%) cuando en el #484 eran 42.147 de
1,19 M: casi toda fecha de expedicion vivia en personas que el universo
correcto deja fuera. Es plausible -- la RPU es otra poblacion --, pero es
exactamente el patron de la rama que nadie mira (`NOV-AE`, `NOV-UB-12`). Antes
de darla por buena hay que contar en DEV cuantas personas de la RPU traen
`expeditiondate`. No se abre trabajo sobre esto hasta tener ese numero.

**CERRADA (2026-10-26): el dato NO existe y el ranking no se come nada.** De las
58.878 personas de la RPU, **862** traen `issuedate`, las 862 en la
identificacion validada y **cero** solo en otra. La tabla tiene 861. El
`ROW_NUMBER` de `v_xpm_persona_basica` no descarta ninguna fecha.

## El ciclo GEO con dato real: seis de siete dominios, y lo que NO prueba (2026-12-12)

**`mat_info_punto_interes` DEJA DE SALIR EN CERO: 223.587 filas.** Era el
ultimo dominio que nunca habia producido una fila en DEV ni en QA, y no por
codigo que faltara: arranca `FROM bdm_datos.geo_distancias`
(`sp_novedades_punto_interes_edf.sql:117`) y esa tabla solo la llena el COPY
de la respuesta de ArcGIS, que nunca habia llegado.

**LO QUE SE HIZO: un simulador del sistema EXTERNO para la via real**,
`dt/docs/geo/gen_respuesta_arcgis.py`, hermano de `sp_geo_simular_arcgis_mock`
pero del lado de S3. Lee el Insumo_GEO que el exportador dejo en
`reconocer_input/` y produce los dos archivos del contrato `Salida_Geo.pdf`.

| Medida | Resultado |
|---|---|
| Lote 1 | `cargado`, `conteo_cargado` = `conteo_esperado` = **142.437** |
| `geo_atributos` | **M 102.992** geocodificada, **U 39.445** no geocodificada |
| `geo_distancias` | **308.976**, 3 puntos de interes por ubicacion con match |
| `mat_info_punto_interes` | **223.587**, con los **34 de 34** tipos homologados y cero NULL |

**LO QUE ESTO PRUEBA, QUE ES LA CADENA Y NO EL PROVEEDOR:** el contrato de 32
columnas entra por el COPY, el gate de conteo cuadra, los tres `UPDATE` por
Status aplican exacto, el cargador de distancias respeta la llave unica
`(cod_dw_ubic, tipo_punto_interes, cod_punto_interes_host)`, la homologacion
casa y las siete MAT consumen el resultado.

**LO QUE NO PRUEBA, Y CONVIENE NO VENDERLO:** nada sobre ArcGIS. El contenido
de los archivos lo escribimos nosotros, de modo que la hipotesis de que la
col07 traiga el codigo Host sigue abierta -- solo la cierra un archivo real.
Y **la Regla 3 BAJO de 13 a 10**: las coordenadas sinteticas llevan un
desplazamiento de +-0,15 grados, unos 15 km, con el que la R3 encuentra menos
pares cercanos. No dice nada del port.

**`mat_info_movilidad` SIGUE EN CERO Y ESO ES CORRECTO.** Su disparador es que
cambie el TEXTO de la direccion entre dos corridas
(`sp_novedades_movilidad_edf.sql:142`); ciudad, codigo DANE y estrato solo
CLASIFICAN el evento (`:134-137`). Dar coordenadas nuevas no mueve ni una
fila, y pedirselo seria no haber leido el SP.

**TRES DEFECTOS QUE LA PRUEBA DESTAPO, Y LOS TRES VALEN MAS QUE EL DATO:**

| # | Que | Estado |
|---|---|---|
| 1 | **el cargador se caia ante una fila `U` sin coordenadas**, que es justo la que ArcGIS no pudo geocodificar. El cast estaba en el mismo `AND` que su guarda: clase D-DEMO-01 por tercera vez | **ARREGLADO** (pgm SLCOPRBA-1450): el `CAST` pasa al `THEN` de su propio `CASE` y la fila se rechaza sola sin tumbar el Lote |
| 2 | `V_TIPO_PUNTO_INTERES` no estaba entregado y `descripcion_tipo_punto_interes` iba con el codigo crudo | **ENTREGADO y persistido** (strct SLCOPRBA-1449, 75 filas). De paso **cierra la hipotesis de la llave** de `27_ddl_catalogo_hom_tipo_pto_int.sql`: los 34 `valor_fuente` son un subconjunto de los 75 Host, medido 34 de 34 |
| 3 | el `\N` del `null_string` **llega como texto literal** y el `''` entrecomillado tampoco sirve | anotado en `dt/docs/geo/README.md`; el simulador escribe coordenadas en todas las filas para esquivarlo |

**Y UNA LECTURA MIA QUE ERA FALSA Y SE CORRIGIO EN CALIENTE:** dije que un
archivo viejo en `reconocer_output/` envenenaria la siguiente corrida. **No
lo hace.** El COPY lee el prefijo entero, pero el SP solo recorre los lotes en
estado `exportado` (`sp_rcn_geo_02_buscar_resultados.sql:180-185`) y el
cargador se queda solo con las filas de SU lote
(`sp_geo_cargar_georreferenciacion.sql:221-227`): un lote ya `cargado` no
vuelve a mirarse. Lo unico que cuesta es leer de mas. **El unico caso que si
rompe son dos archivos del MISMO lote con contenido distinto.**

**NI EL SP NI EL ROL PUEDEN ARCHIVAR LO CONSUMIDO**, por si alguien lo
propone: el rol de GEO solo tiene `GetObject` en `reconocer_output/`, y
Redshift no mueve objetos de S3 desde SQL. Esperar que ArcGIS limpie tampoco
tiene sentido -- no sabe cuando lo consumimos. Si el bucket crece, la salida
es una politica de ciclo de vida sobre el prefijo, y va en
**`TF_RCNCR_WS5_INFRA`**, que es el repo de IaC que crea el bucket y el rol de
GEO. No en estos cuatro.

**COMO SE REPITE**, que es lo que ahorra el dia siguiente: el procedimiento
entero, los cuatro errores que costo y el `UPDATE` que devuelve un lote a
`exportado` para reintentarlo estan en `dt/docs/geo/README.md`, y el
verificador en `dt/docs/geo/verificar_carga_geo_dev.sql`.

## El primer DELTA con dato real: el suelo medido, y el DELTA no es mas barato (2026-12-13)

**CORRIO, Y LA DECISION DEL 2026-10-30 DE NO MEDIRLO LA REABRIO EL USUARIO.**
Lote `20261213` disparado desde el Framework Batch con
`reconocerdeltaval1-20261213-2612.val`, detras del FULL del lote `20261216`.

**LO QUE MIDIO ES EL SUELO, Y ESO ERA LO ESPERADO:** la frontera que dejo el
FULL (`2026-10-31`) coincide con la fecha MAXIMA del dato
(`v_xpm_relacion_persona_ubicacion`, en **`bdm_tempo`** y no en `bdm_datos`),
de modo que el origen no se habia movido.

| `unif_alcance_censo`, lote 20261213 | |
|---|---|
| `ventana_por_fecha` | **50** |
| `ventana_en_la_frontera` | **50** -- iguales: novedad real CERO |
| `ventana_por_fecha_nula` | **29.944** = el **99,8%** de la ventana |
| `ventana_personas` | 28.421 |
| `universo_relaciones` | **51.259**, el **30,5%** de las 167.844 del FULL |

**`ventana_por_fecha = ventana_en_la_frontera` NO ES UN DEFECTO**, y es justo
para lo que esa columna se construyo: el predicado es `>=` **inclusivo**, asi
que lo fechado EXACTAMENTE en el watermark reentra en todos los DELTA para
siempre. Cincuenta relaciones que volveran a entrar en cada corrida mientras
nadie mueva el origen.

**Y LA AMPLIFICACION POR PERSONA FUE 1,8, NO 17,5.** En el DELTA de DEV del
lote `20261117` eran 1.198 relaciones -> 858 personas -> 14.984 relaciones
(17,5 por persona); aqui 29.994 -> 28.421 -> 51.259. **El factor no es una
constante del diseno: depende de a quien le caiga la rama nula.** Alli cayo
sobre gente con muchas ubicaciones; aqui, sobre 28.421 personas con 1,8 de
media. Una cifra tomada de la otra corrida habria estado 10x mal.

### EL DELTA TARDO LO MISMO QUE EL FULL HACIENDO EL 30% DEL UNIVERSO

**Y la `regla2` SUBIO.** Medido en `unif_control_etapa`, las dos corridas:

| Etapa | FULL (167.844) | DELTA (51.259) |
|---|---|---|
| regla1 | 12 s | **17 s** |
| **regla2** | **70 s** | **83 s** |
| geo | 25 s | 10 s |
| regla3 | 10 s | 8 s |
| **total** | **117 s** | **118 s** |

**Es la HERMANA exacta de la nota del Ordenamiento en mock**, donde el DELTA
tarda 7x y 13x el FULL haciendo el 98% del trabajo. Lo que esta seccion anade
es que **el patron tambien aparece en Unificacion y con dato real**, no solo en
el mock del Ordenamiento.

**LA CAUSA ES HIPOTESIS, NO DATO**, y el sospechoso es el mismo de alli: el
FULL **trunca** `unificacion_direccion` en su paso 6
(`16_sp_unificacion_ciclo.sql:243`) y el DELTA **no**, de modo que el DELTA
deriva `ind_unificacion` con un `LEFT JOIN` contra una tabla que ya trae filas
y las seis `regla2_esc*` barren sobre ese estado. 6.131 filas no explican 13 s
por si solas: hace falta `stl_query` acotado a la ventana de la etapa.

**Y ESO TUMBA UNA FRASE QUE ESTA BITACORA DABA POR ESTRUCTURAL:** decia que
"la razon por la que el DELTA es mas barato, al margen del volumen, es que el
FULL trunca `unificacion_direccion` y el DELTA no". **Medido, es al reves**: eso
es justamente lo que lo encarece. Octava medida equivocada de esta bitacora, y
la primera que invirtio el signo de una causa.

**LAS SEIS `regla2_esc*` DAN 81-82 s CADA UNA Y NO SE PUEDEN REPARTIR**, como
ya estaba escrito: se abren todas antes y se cierran todas despues, de modo que
son el mismo intervalo seis veces. El reparto fino solo sale de
`unif_escenario_censo` y de `stl_query`.

### Que NO prueba, y que queda

- **no prueba nada del DELTA con cambios reales, y en DEV NO SE PODRA NUNCA**
  (usuario, 2026-12-13): *"en dev los datos de edf casi no cambian"*. De modo
  que todo DELTA lanzado en DEV medira el suelo y `ventana_por_fecha` seguira
  igualando a `ventana_en_la_frontera` corrida tras corrida, con las mismas 50
  relaciones reentrando. **No es una medicion que salio pobre: es que en DEV la
  otra cifra no existe.** Por eso el modo incremental se certifica en el
  **mock**, que es el unico sitio donde podemos provocar los cambios que lo
  prueban -- la decision del 2026-10-30 era la correcta --, y el coste real del
  DELTA solo se mide en PDN;
- **y eso hace el hallazgo de tiempos mas fuerte, no mas debil**: el DELTA hizo
  lo MINIMO posible -- 30,5% del universo y cero novedad -- y aun asi tardo lo
  mismo que el FULL. Si ya empata en el mejor caso, con cambios reales solo
  puede ser peor;
- **no hubo corridas manuales envenenando el watermark**: `unif_control` trae
  exactamente dos filas, el FULL y este DELTA, y el `MAX(watermark_nuevo)` sin
  acotar por lote resolvio bien;
- **el tiempo es el trabajo abierto, no la correccion**: antes de tocar nada
  hay que medir con `stl_query` en que se van los 83 s de la `regla2` del
  DELTA. Repetir el error del 1 de diciembre -- suponer la causa -- costaria
  otra vuelta.

## El universo real entra al 26%, y las tres cuartas partes que se caen son NITs

**MEDIDO EN DEV, SUMA EXACTA, Y NADIE LO HABIA MIRADO.** El embudo de entrada de
la via real:

| | Relaciones | % |
|---|---|---|
| `v_xpm_relacion_persona_ubicacion` | **299.575** | 100% |
| Caen por **bloqueada** | **221.383** | **73,9%** |
| **Entran al proceso** | **78.192** | **26,1%** |

221.383 + 78.192 = 299.575. El filtro es
`sp_unificacion_r1_preparar_insumo.sql:52,104,105`, y el `INNER JOIN` contra
`v_xpm_ubicacion_estandarizada` de esa linea 52 **no descarta nada**: la
estandarizacion cubre el 100% de las 114.703 ubicaciones.

**Y ESE REPARTO ES UNA FOTO DE LA CORRIDA, NO UN INVARIANTE: SE MOVIO
(2026-10-30).** Re-medido hoy sobre la misma vista, el **total es identico** --
299.575 -- y el reparto **no**: `221.195` bloqueadas y `78.380` que entran, 188
relaciones que cambiaron de lado. Como el total no se movio, no entraron ni
salieron filas: lo que cambio es el `blockreason` del suscriptor en origen.
`personas` son **58.878** y `ubicaciones_fisicas` **114.703**, las dos iguales a
las del #491.

**La columna DEV de la pagina se queda con las cifras del #491**, no con las de
hoy: 221.383 / 78.192 / 19 / 185.242 / 363.327 son **una sola corrida** y
mezclarlas con una medicion posterior rompe la coherencia de la columna -- y
deja un hueco de 173 contra el censo (`19 + 78.188`) que alguien veria. **Un
numero del datashare lleva fecha**, igual que un criterio lleva cita.

**Y CONFIRMA LA CORRECCION DE `cod_dw_ubic`:** `ubicaciones_fisicas` sale
**menor** que el total en los dos ambientes -- 114.703 de 299.575 en DEV y
120.452 de 302.112 en QA --. Con `cod_dw_persona_ubic` daba 302.112 clavado, que
era el sintoma de estar contando el CONTACTO y no la ubicacion.

**OJO AL MEDIR ESTO DESPUES DEL BUILD, QUE ES DONDE ESTA TABLA SE EQUIVOCO.** La
consulta lanzada al terminar reparte `221.383 + 19 + 78.173` y presenta esas 19
como una tercera rama, "caen por ya unificada". **Son la salida de esta misma
corrida, no una herencia:** `ind_unificacion` no llega del datashare, se
**deriva** de `bdm_datos.unificacion_direccion` -- una relacion esta unificada si
y solo si aparece como HIJA ahi (`02_vistas_insumo_edf_views.sql:286-311`,
`:326-327`) -- y el FULL **trunca esa tabla en el paso 6, antes de preparar el
insumo** (`16_sp_unificacion_ciclo.sql:204-214`). Al arrancar caian **cero**, de
modo que entraron 78.192. En un DELTA ese filtro si es real y si las dejaria
fuera.

**EL BLOQUEO CAE SOBRE PERSONAS JURIDICAS, y por eso es correcto.** De las
personas con mas de 500 relaciones: **106 son NIT con 134.357 relaciones** --el
44,9% de la RPU entera-- y 8 son CC con 7.257. Son empresas con cientos de
sedes, las marca el `blockreason` del suscriptor
(`02_vistas_insumo_edf_views.sql:219-220`) y el legado las anti-une igual.

**Y ESO EXPLICA LA TASA DE UNIFICACION, QUE PARECIA UN DEFECTO Y NO LO ES.**
Con dato real la Unificacion produce **19 filas**: R1 **cero**, R2 **dos**, R3
**diecisiete** (`unifica_atributos` sella la regla: 1=R1, 2=R2, 3=R3, literal
del INSERT de cada `_persist`). La causa no es el port: **las direcciones con
mas probabilidad de estar duplicadas son justo las que el filtro saca antes de
empezar**. Quitadas las empresas quedan personas naturales con 1,33 ubicaciones
de media, y con 1,33 no hay nada que unificar.

**La prueba de que el port no tiene hueco es el censo de escenarios**
(`unif_escenario_censo`, que escribe `sp_unificacion_regla2.sql`): la fila
`BRECHA -- sin resolver, tenia pareja posible` da **0**, y `sin pareja posible
(un solo complemento en el grupo)` da **78.188**. No hay un solo caso en que
existiera pareja y ningun escenario la resolviera.

**Y EN QA ESA FILA DIO 175, QUE NO ERA UN HUECO DEL PORT SINO DE LA MEDIDA
(2026-10-30).** Medido hasta el final, que es lo unico que cierra una pregunta
asi: los **35** grupos de una corrida (175 son ~5 corridas acumuladas; el censo
no se trunca en la via real) tenian **todos la misma forma** -- dos filas con el
MISMO complemento y una vacia -- y **los 35 estaban ya unificados**. El caso es
este: grupo de tres, `A` y `B` con el mismo complemento y `C` vacia; `esc1`
resuelve `C -> A`; el censo excluye a `C` por su sello y a `A` por la rama
`PADRE`, y **`B` no es ninguna de las dos**, de modo que se quedaba clasificada
`SIN_RESOLVER` sin que nada hubiera fallado.

**Es el HERMANO del defecto del job #310**, el que hizo nacer la rama `PADRE`
-- alli los padres inflaron la brecha de ~6.000 a 31.000 --, un escalon mas
abajo. Corregido acotando la ventana con un `CASE` a las filas que siguen sin
resolver (`sp_unificacion_regla2.sql` y su espejo mock). El cambio **solo puede
estrechar** el cubo `SIN_RESOLVER`, y **ningun criterio lo lee**: los cinco que
tocan el censo filtran por `n_id`. Radio de impacto cero en el tablero.

**LA LECCION, Y YA VA DOS VECES EN EL MISMO SITIO: una medida de observabilidad
tambien se equivoca, y cuando lo hace inventa un defecto que no existe.** Antes
de abrir trabajo por una cifra, hay que preguntarse si la cifra mide lo que dice
medir. Aqui costo dos hipotesis mias -- primero `A6`/`E6`, luego un fallo de
`esc1` -- y las dos cayeron contra el dato.

**Y EL DETALLE NO SOBREVIVE A LA CORRIDA**, que es por lo que hizo falta
reconstruirlo: el censo guarda conteos y los calcula sobre
`bdm_tempo.stg_regla2_e2`, que `sp_unificacion_regla2.sql:218` borra al cerrar
la regla. La reconstruccion, con el criterio de lectura caso por caso, queda en
`dt/docs/framework_batch/brecha_r2_detalle.sql`.

**EL GRANO DE LA RPU SON CANALES, NO UBICACIONES**, y conviene no confundirlos:
299.575 filas sobre **114.703 ubicaciones fisicas** son ~2,6 filas por
ubicacion, que son los canales de contacto de cada una. Las 114.703 son
exactamente el `conteo_esperado` del Lote GEO, porque GEO trabaja al grano de
ubicacion. Las 8 CC con mas de 500 relaciones estan en ese mismo ratio (3-16
filas por ubicacion, con 51-207 ubicaciones distintas cada una): **no es un
colapso de llave**, es calidad de dato del origen sobre el 2,4% del universo.

**LA LECCION, Y VALE PARA CUALQUIER TASA:** un porcentaje bajo no prueba un
defecto mientras no se sepa **a quien se le aplica**. Aqui el denominador estaba
recortado al 26% y la poblacion superviviente era justo la que no puede
ejercitar la regla. Es la hermana de "un DELTA en cero no prueba que no haya
cambios".

### Tiempos de la cadena real (job #491, pasada 1)

| Proceso | s | Etapa que se lo lleva |
|---|---|---|
| Unificacion | **130** | **regla2: 73 s, el 56%** |
| Ordenamiento | 61 | preparar: 24 s |
| Novedades | 70 | ubicacion 23 + ubi_agregada 21 |
| **Cadena** | **263** | 58.878 personas, 185.242 scores, 363.327 filas MAT |

**Los 73 s de la R2 se gastan barriendo 78.188 grupos de UNO.** No es una
cascada cara resolviendo poco: es un barrido sobre un universo sin duplicados.

**EN EL MOCK EL DELTA DEL ORDENAMIENTO ES MAS LENTO QUE EL FULL, Y NADIE LO
HABIA MIRADO (2026-10-30).** Medido en `bdm_stage.mock_ord_control`, los tres
ciclos de la bateria:

| Ciclo | Lote | Personas | Scores | s |
|---|---|---|---|---|
| FULL | 1356601 | 92.800 | 305.800 | **43** |
| DELTA1 | 1356602 | 90.800 | 300.800 | **303** |
| DELTA2 | 1356604 | 90.800 | 300.800 | **568** |

**No es que el DELTA haga menos trabajo y tarde mas por poco: hace el 98% del
trabajo del FULL y tarda 7x y 13x.** El universo apenas se estrecha -- el ARQ 96
y poco mas --, de modo que la diferencia no sale del volumen.

**La causa es HIPOTESIS, no dato**, y el sospechoso es la limpieza:
`score_ordenamiento` no se trunca nunca y su unico borrado es
`DELETE ... WHERE id_buro_persona IN (stg_ord_personas_alcance)`, que en DELTA
cae sobre una tabla que ya trae los scores reales mas los de los ciclos
anteriores. El FULL de la primera pasada la encuentra practicamente vacia de
mock. **No bloquea nada** -- el tablero no mide tiempos -- pero esta al reves de
lo que se cuenta del incremental, y conviene saberlo antes de presentar que el
DELTA es mas barato.

**Y OJO A UNA FILA QUE NO ES DE LA BATERIA:** `mock_ord_control` trae tambien un
FULL con **lote 7001**, que no sale de ningun runner -- 7001 es un
`id_buro_suscriptor` del seed (`seed_mock_matriz_ord.sql:176`) --: es una
invocacion a mano posterior al ultimo reset. El reset SI trunca esa tabla
(`reset_mock.sql`), y el `diff` de los `TRUNCATE` contra el e2e sigue saliendo
vacio.

**Y OJO AL LEER ESOS TIEMPOS, porque tres cosas los acotan:** los 8 s de `geo`
son el coste de **fallar** en el `UNLOAD`, no de exportar; el volumen de DEV
esta ~20x por debajo del buro (1.194.682 contra 58.878); y la segunda pasada
arranca tras 25 minutos de bateria mock, de modo que no es comparable con la
primera.

**EL REPARTO POR ETAPA NO SALE DE LAS TABLAS DE TRAZA.**
`unif_control_etapa` y `ord_control_etapa` traen los conteos en **0 literal**
(`16_sp_unificacion_ciclo.sql:282`, `:302-308`: son marcadores, y el propio
comentario de `:255-257` lo dice), y las seis `regla2_esc*` se abren todas antes
y se cierran todas despues, de modo que sus 71-72 s son el mismo intervalo
repetido seis veces. El reparto de la R2 solo puede salir de
`unif_escenario_censo`; el de tiempos finos, de `stl_query` acotado por la
ventana de la etapa. Consultas en `dt/docs/DRILLDOWN_VIA_REAL.sql`.

## El primer FULL en PDN murio a las 19 horas, y la causa es el PLAN (2026-12-01)

**NO FUE EDF NI LA CAPACIDAD: LA CONSULTA MOVIO 7.931 MILLONES DE FILAS Y
383 GB POR LA RED.** Query `2847210`, abortada el 2026-12-01 08:34:46 con
`Query aborted due to read failure on a perm block` (codigo 1103, nodo 1,
`fdisk_api.cpp:687`), dentro de `sp_unificacion_r1_preparar_insumo` creando
`bdm_tempo.stg_regla1_insumo` (`:37`, `:51`).

**LO QUE MATA LA HIPOTESIS DEL "DATASHARE LENTO", Y ERA LA MIA:** `stl_query`
trae las tres sentencias de la corrida y la materializacion de
`v_xpm_cuenta_bloqueada` sobre `xpm_bestaccounts` es la query `2847201`, que
tardo **143 segundos** y salio bien. **Leer EDF costo dos minutos; las 17,6 h
son de la consulta que lo CONSUME.**

| Query | Que es | s | |
|---|---|---|---|
| 2846806 | `stg_unif_delta_personas` | 5.673 | OK |
| **2847201** | **materializa `v_xpm_cuenta_bloqueada` (lee el datashare)** | **143** | **OK** |
| **2847210** | `stg_regla1_insumo` | **63.257** | **ABORTADA** |

**OJO AL `querytxt` DE `stl_query`, QUE ENGANNA:** para la 2847210 muestra el
texto de la materializacion interna (`CREATE TEMP TABLE volt_tt_...`). El plan
de `stl_explain` lo desmiente: esa consulta hace `Seq Scan on volt_tt_...`
**tres veces**, o sea que lo lee, no lo crea. **El texto de una consulta no
prueba que sentencia corrio: lo prueba el plan.**

**DONDE SE FUERON LAS HORAS, MEDIDO EN `stl_dist` / `stl_bcast`:**
`distribute` 2.180.547.863 filas / 150 GB y `broadcast` **5.751.209.590 filas
/ 232 GB**. `stl_alert_event_log` da **57 alertas** y los broadcast crecen por
segmento: 4,7 M -> 118 M -> 239 M -> **421 millones de filas a cada slice**,
cuatro veces. Entre el segmento 25 y el 29 hay **17 horas en un solo tramo**.

**TRES CAUSAS, Y LAS TRES SON NUESTRAS:**

| # | Que | Evidencia |
|---|---|---|
| 1 | faltan estadisticas | `stl_explain` nodo 0: *"Tables missing statistics: `tipo_ubicacion_dir`, `catalogo_divipola_cabecera`"*. **Son tablas LOCALES nuestras, no del datashare**: culpe primero a las estadisticas de EDF y el motor nombra las nuestras |
| 2 | estimacion delirante | el `Hash Left Join` estima `rows=2,5 x 10^33`. Con esa cifra el optimizador difunde todo |
| 3 | se une por EXPRESIONES | `Hash Cond: regexp_replace(upper(btrim(COALESCE(...))))` contra `catalogo_divipola_cabecera`. **Redshift no puede colocar un join sobre una expresion** -> `DS_BCAST_INNER` en cada nivel |

Y lo que lo multiplica: el plan escanea **cuatro veces**
`xpm_location_val_contactinformations`, `xpm_location` y `xpm`, y **tres
veces** el `volt_tt` de las cuentas bloqueadas. La cadena de vistas obliga a
releer lo mismo.

**Y UNA CIFRA DE ESTA BITACORA QUE ERA FALSA: "el volumen de DEV esta ~20x por
debajo del buro".** Son ordenes de magnitud mas. Estimaciones del plan, no
`COUNT(*)`, pero el orden lo confirman las filas realmente difundidas:

| Relacion | Filas estimadas en PDN | En DEV |
|---|---|---|
| `xpm_location_val_contactinformations` | **3.475.527.304** | 568.657 |
| `xpm_location` | 939.906.682 | |
| `xpm_counterparties` | 478.607.523 | |
| `v_xpm_cuenta_bloqueada` materializada | **126.857.990** | |
| `xpm` | 72.175.388 | |

**LA LECCION, Y ES LA HERMANA DE TODAS LAS DE AQUI: UN VERDE EN DEV NO MIDE UN
PLAN.** En DEV la cadena entera son 263 s y el optimizador elige bien porque
todo cabe; el defecto **no se reproduce alli ni en principio**, igual que el
overflow de `numero_puerta` de D-DEMO-01. El banco tampoco: no tiene volumen ni
distribucion. **Sexto punto ciego, y el primero que no es de motor, de dialecto
ni de dato, sino de VOLUMEN.**

**QUE QUEDA ABIERTO:**

- el aborto por bloque sigue sin causa raiz y es de AWS Support, pero **es un
  sintoma de una consulta de 17,6 h moviendo 383 GB, no la causa**;
- **relanzar tal cual da el mismo resultado**: dije primero "relanzar sin
  cambiar nada" y eso valia cuando el tiempo era inexplicado;
- lo barato es `ANALYZE` sobre `tipo_ubicacion_dir` y
  `catalogo_divipola_cabecera`; **lo que lo arregla es aterrizar las lecturas
  del datashare en tablas locales con `DISTKEY` una sola vez** y unir despues
  localmente, lo que mata las cuatro relecturas y permite colocar los joins.
  Es cambio de codigo en `sp_unificacion_r1_preparar_insumo` y su espejo mock.

El script de diagnostico, con los once bloques y las tres correcciones que
costo (`stl_error.process` es un NOMBRE y no el pid; `label` va en el
`GROUP BY`; `unif_control` no tiene `fecha_inicio` ni `ultimo_error`), queda en
`dt/docs/incidentes/diagnostico_query_2847210.sql`.

## La Fase 1 contra ese plan: la base se materializa una vez, y lo que costo (2026-12-02)

**HECHA Y VERDE EN EL BANCO; EN REDSHIFT REAL NO ESTA MEDIDA.** El arreglo que
la seccion de arriba dejaba apuntado -- aterrizar la lectura del datashare una
sola vez -- ya esta: `bdm_datos.sp_preparar_base_contacto_{edf,mock}` deja tres
tablas por lote y las vistas hermanas las leen.

| Tabla | Que es | Quien la lee |
|---|---|---|
| `bdm_tempo.stg_base_contacto` | `v_xpm_contacto_direccion` ya filtrada por `COALESCE(bloqueado,0)=0` | las tres hermanas (`02_vistas_insumo_edf_views.sql:395`, `:481`, `:536`) y los dos lectores del preparar del Ordenamiento |
| `stg_ubic_bloqueada` | el `DISTINCT` de los ids con alguna fila bloqueada | Novedades (2 puntos) y el anti-join del preparar del Ordenamiento |
| `stg_reporte_conteo` | `COUNT(DISTINCT id_buro_suscriptor)` por ubicacion | R1 y R2 |

**EL `CALL` VA EN OCHO SITIOS Y NO EN TRES**, que es lo que el plan decia: los
tres ciclos, sus tres espejos, el wrapper del nivel 2 del Framework y
`sp_ordenamiento_ejecucion_edf`, que no abre corrida y puede invocarse suelto.
El SP no hace nada si la base ya existe para ese lote, de modo que las llamadas
de mas son un `SELECT` a `stg_base_contacto_ctl`. Medido: 7 lotes de la
bateria, **una** fila por lote.

**LAS CUATRO TABLAS NO ESTAN EN EL DDL DE `strct`, Y ESO TIENE DOS
CONSECUENCIAS QUE HAY QUE SABER.** Se quedaron fuera para no cruzar el tope de
1.200 celdas del snapshot (`strct` va por 1.157; declararlas lo pondria en
~1.217, rojo), y como las crea un CTAS dentro de un cuerpo de procedimiento no
cuentan. A cambio: **no existen hasta que el SP corre**, de modo que en el
reset van con `DROP TABLE IF EXISTS` y no con `TRUNCATE` -- un `TRUNCATE`
contra lo que no existe es un `[REDSHIFT:112]` en ambiente limpio --, y el
banco necesita crearlas vacias antes de la fase `strct`.

### La regresion que costo: un filtro que deja de filtrar no se parece a un fallo

**EL COMMIT QUE CABLEO LAS VISTAS (strct `6128108`) NEUTRALIZO EN SILENCIO
TODOS LOS PREDICADOS DE BLOQUEO DEL PAQUETE, Y ERAN CUATRO SITIOS.** Es la
leccion mas transferible de esta fase:
`v_xpm_relacion_persona_ubicacion` paso a leer la base -- ya filtrada -- y la
otra rama de su `UNION` emite el literal 0, de modo que **en esa vista
`bloqueado` solo puede valer 0**. Todo lo que preguntaba por ella dejo de
excluir a nadie:

| # | Donde | Que dejo de hacer |
|---|---|---|
| 1 | `sp_novedades_ubicacion_edf.sql:138-143` | el anti-join de la etapa 1 |
| 2 | `:441-444` | el `MAX(bloqueado)` que alimenta `FLAG_OP = 'E'` |
| 3 | `sp_ordenamiento_preparar_insumos_edf.sql`, el anti-join de `stg_rpu_post_unificacion` | el filtro que la Fase 3 anadio y midio con el ARQ 59 |
| 4 | `sp_cert_evaluar_criterios_mock.sql`, `R1-06` y `G-04` | pasaron de PASSED a SIN_DATO |

**NINGUNA PERDIA UNA FILA NI LEVANTABA UN ERROR.** Las tres primeras eran
invisibles para la bateria, porque `NOV-UB-13` y `NOV-UB-15` exigen cero bajas
(`FLAG_OP = 'E'` es codigo muerto en el AS-IS) y sacar bloqueadas del scoring
no mueve `CA-F03`. **La unica que se vio fue la cuarta, y se vio porque el
titular bajo de `50|50|0` a `50|48|2`.** Sin ese tablero, el paquete se habria
desplegado con tres filtros muertos.

Los tres primeros leen ya `stg_ubic_bloqueada`. El cuarto lee la **tabla base**
(`bdm_stage.relacion_persona_ubicacion`), siguiendo el patron que ese archivo
ya usaba para `ind_unif_base`: **una medida de observabilidad no debe depender
de la tabla de staging que el reset borra.** Y de paso cayo otra nota
envejecida: el comentario de `G-04` decia *"el seed nunca escribe
bloqueado"*, falso desde que SLCOPRBA-1355 sembro el ARQ 59.

**Y OTRA COLUMNA QUE EL ESPEJO MOCK NECESITA Y LA REAL NO: `ind_unificacion`.**
En la via real es `NULL` constante -- el datashare no lo publica y la
derivacion la hace el `LEFT JOIN` contra `unificacion_direccion` --, pero en el
mock esta **sembrado** (`seed_mock_matriz.sql:63`, arquetipo YA_UNIF) y es su
**unico portador**: al arrancar un FULL `unificacion_direccion_mock` esta
truncada y el join no aporta nada. Sin esa columna en la base, YA_UNIF dejaba
de certificar "las direcciones ya unificadas no deben volver a tomarse", y en
silencio. Las dos vistas base quedan en **30 columnas, mismos nombres y mismo
orden** (de paso se corrigio que el espejo declaraba **28 y la real 29**: le
faltaba `bloqueado`, con lo que el SP mock filtraba por una columna que su
fuente no expone -- error semantico que `validar.sh` no ve).

### Dos formas nuevas en que POSTGRES es MAS ESTRICTO que Redshift

Las dos salen de lo mismo: en Postgres no existe `WITH NO SCHEMA BINDING`.

| Que | Sintoma en el banco | En Redshift | Compensacion |
|---|---|---|---|
| `CREATE VIEW` resuelve sus referencias | `relation "bdm_tempo.stg_base_contacto" does not exist` al desplegar | la vista se crea sin resolver nada | `banco/fase1_base_contacto.sql`, las dos tablas vacias antes de la fase `strct`. **Generado de `information_schema`**, no escrito a mano |
| `DROP TABLE` choca con las vistas dependientes | `cannot drop table ... because other objects depend on it` | no hay dependencia registrada y el `DROP` pasa | reglas **T12/T13** de `transpila.py`, hermanas de la T11: el par `DROP`+`CTAS` se vuelve `TRUNCATE`+`INSERT`, solo para esos dos nombres |

**Un `CASCADE` habria sido peor que el error:** borraria las tres vistas y
nadie las recrea en la fase `dt`. Las dos son compensacion del motor; el repo
es correcto para Redshift y no cambia.

**Y UN HALLAZGO DEL BANCO QUE NO ESTABA EN NINGUN SITIO: SU CADENA REAL NUNCA
HA PROCESADO UN DATO.** El stub del datashare tiene **cero filas** en `xpm`,
`xpm_location` y `xpm_location_val_contactinformations`. Un `fase dt` verde
prueba que el SQL ejecuta, **no que calcule nada**. Era invisible hasta que la
guarda de cero filas del SP lo grito.

**POR ESO LA GUARDA DISTINGUE DOS CEROS, y la distincion es barata:**
`base = 0` con `bloqueadas > 0` es el filtro llevandose el universo entero y se
**aborta**; `base = 0` con `bloqueadas = 0` es la fuente vacia y queda en
`WARNING` con `filas = 0` en el control. **No se cuenta la fuente para
separarlos**: en PDN ese `COUNT(*)` son 1.686 M filas, o sea pagar otra vez lo
que esta Fase quita.

### Que queda

- **el beneficio no esta medido**: lo barato es el `EXPLAIN` del bloque F0-3a
  de `dt/docs/incidentes/fase0_medicion_plan_pdn.sql`, que hoy da **29
  `DS_BCAST_INNER`** y cuatro escaneos de
  `xpm_location_val_contactinformations`. Es gratis y no ejecuta nada;
- los dos numeros de `dt/docs/incidentes/fase1_medicion_previa_pdn.sql` (el
  reparto real de bloqueadas en PDN y el espacio libre) siguen sin salir;
- **la Fase 2** (el mapa de ciudad, cuatro joins por expresion) y **la Fase 3**
  (desmontar los monolitos R1 y R2, que es lo que ataca los 120 GB de derrame)
  estan disenadas y sin empezar.


## La capa de observabilidad: que conteo es real y cual no (2026-11-16)

**SON TRES NIVELES Y SE LEEN EN TRES PREGUNTAS, EN ORDEN.** `*_control` (una
fila por corrida), `*_control_etapa` (una por etapa) y los censos
(`ord_alcance_censo`, `unif_alcance_censo`, `unif_escenario_censo`).

1. **Reviento?** -> `estado` del nivel 1. `completado` dice que no hubo
   excepcion. **Nada mas que eso.**
2. **Se quedo a medias?** -> las etapas del nivel 2 en `completado`.
3. **Hizo algo?** -> los conteos. **Es la unica pregunta que importa y la
   unica que el verde no contesta.** GEO falla y la cadena sigue verde; un
   DELTA en cero no prueba que no haya cambios; y en DEMO el gate imprimio
   `CERTIFICACION OK` evaluando un `cert_resultado` truncado.

| Conteo | Real? |
|---|---|
| `unif_control`, `ord_control`, `nov_control` | **si** |
| `ord_alcance_censo`, `unif_alcance_censo` | **si** |
| `nov_control_etapa`: `filas_altas` / `cambios` / `bajas` | **si.** Es el mejor detector de cambio que hay |
| `unif_control_etapa` y `ord_control_etapa` | **NO: 0 literal.** Marcadores. Valen por estado y tiempos |

**LA VENTANA DEL DELTA YA SE MIDE, Y ANTES SE SUMABA SIN SEPARAR:**
`bdm_datos.unif_alcance_censo` (`strct/11e`, espejo `_mock` en `11f`). El
universo del DELTA son DOS ramas
(`sp_unificacion_r1_preparar_insumo.sql:32-34`): `fecha >= watermark` y
`fecha IS NULL`. La segunda entra **se haya movido el origen o no**, de modo
que `unif_control.relaciones_entrada` a secas no contesta "entro algo nuevo?".
Medido en DEV, DELTA del lote `20261117`:

| | |
|---|---|
| `ventana_por_fecha` | **96** |
| `ventana_en_la_frontera` | **96** -- o sea, cero novedad real |
| `ventana_por_fecha_nula` | **1.102** |
| `ventana_personas` | **858** |
| `universo_relaciones` | **14.984** = lo que `unif_control` reportaba |

**`ventana_en_la_frontera` ES LA COLUMNA QUE NO EXISTIA EN NINGUN SITIO.** El
predicado es `>=` **inclusivo**, asi que lo fechado EXACTAMENTE en el watermark
reentra en TODOS los DELTA, para siempre. Si `por_fecha = en_la_frontera`, no
entro nada nuevo aunque la cifra no sea cero. En FULL las cuatro `ventana_*`
van en **NULL**, no en 0: no hay ventana que medir, y un 0 mentiria igual que
un DELTA en cero.

**Y LA AMPLIFICACION DE 1.198 A 14.984 ES POR DISENO, NO UN DEFECTO.** La
ventana entra **por fila** y el universo se arma **por persona**
(SLCOPRBA-1355, para que GEO y las reglas vean lo mismo): 1.198 relaciones
arrastran a sus 858 duenos, que poseen 14.984 relaciones. 17,5 por persona
contra las ~1,33 ubicaciones de media del universo natural, porque la rama
nula cae sobre gente con muchas ubicaciones.

**UNA HIPOTESIS MIA CAYO AQUI, Y CONVIENE QUE NADIE LA REPITA:** di por
defectuoso que `nov_control_etapa.relaciones_entrada` reportara **60.523**
donde Unificacion reportaba 858 personas, con el mismo predicado sobre la
misma columna de la misma vista. **No es un defecto: es el contrato.**
`sp_novedades_ubicacion_edf.sql:75-85` usa la ventana **solo para decidir la
etiqueta `I` o `A`**; el universo base (paso 7 del legado,
`:108-145`) arranca de la RPU **entera**, con los tres filtros del legado y
**ninguno de fecha**. Y eso es lo correcto: `111.BTQ:817-836` hace
`DELETE ... ALL` de las siete `MAT_*` antes de cargar -- **el AS-IS
reconstruye la foto completa en cada corrida**, y el contrato decidido el
2026-10-20 es **foto completa + delta**.

**La consecuencia practica: `relaciones_entrada` de Unificacion y la de
Novedades NO son comparables y nunca lo fueron.** Una es una ventana, la otra
un barrido, las dos correctas. Estuve a punto de "arreglar" la de Novedades y
habria roto una columna que media bien. **Antes de corregir una medida, leer
que contrato implementa.**

**Y UN RIESGO LATENTE DEL WATERMARK, que hoy no mordio:** se lee como
`MAX(watermark_nuevo) WHERE estado = 'completado'`, **sin acotar por lote**.
En `nov_control` de DEV conviven el lote `1356301` de `deploy.par`, el
`20261117` y el **`7001` de la corrida manual del 2026-10-29**, la que ya
falseo tres lecturas. Los tres valen `2026-09-30` y no hubo dano, pero una
corrida a mano con un watermark adelantado dejaria ciegos a los DELTA
siguientes.


**Y EL BATCH NO LEE NINGUNA DE LAS SIETE TABLAS DOMINIO.** Cero coincidencias de
`mat_info_*` ni `mat_ubicacion_*` en los 36 archivos de
`dt/docs/legado_teradata/batch/`: el P0033 lee `rec_stage.batch_cubo_*`, que en
Teradata arma `P0032_BATCH_GENERACUBO`, **script ausente del material**.
`CONTRATO_DATOS_ENTREGA_BATCH.md:9` ya lo decia. El eslabon que falta es de las
MAT al cubo, y se cierra contando la cobertura de ese contrato, no con mas
volumen.

## Convenciones de codigo

- **UTF-8 sin BOM. ASCII sin acentos**, a proposito, en todo el repo.
  **El paquete esta limpio y el chequeo 2 de `validar.sh` ya lo EXIGE entero**
  (SLCOPRBA-1355: 58 archivos y 157 lineas, todas comentarios -- 9 en strct,
  37 en pgm, 12 en dt). Dos cosas que conviene saber si se vuelve a tocar:
  **`docs/` y `README.md` quedan fuera a proposito**, porque son prosa en
  castellano y ahi los acentos son correctos; y **habia mojibake** (UTF-8 ya
  leido una vez como cp1252) en `02_vistas_insumo_edf_views.sql`, que hay que
  **decodificar con `cp1252` ANTES de transliterar**. Con `latin-1` la
  conversion revienta en silencio en cuanto la linea lleva un caracter
  tipografico -- una flecha, una raya o una comilla curva, que no existen en
  latin-1 --, la reparacion se salta y el acento acaba convertido en `A3`.
- `NONATOMIC` en toda la cadena de `CALL`. Mezclar modos rompe con
  *"P0001: created in one transaction mode cannot be invoked from another"*.
- Rollback de procedimientos: `DROP PROCEDURE nombre(<firma exacta>);`
  **sin `IF EXISTS`** (Redshift da `syntax error at or near "EXISTS"`).
  Tablas y vistas si usan `IF EXISTS`.
- **Nunca `GRANT ... TO PUBLIC`.** Nunca `DROP SCHEMA ... CASCADE` desde
  `strct` (incidente DEV #256): `bdm_datos` es compartido.
- DDL idempotente: `CREATE TABLE IF NOT EXISTS`, `CREATE OR REPLACE VIEW`.
- Vistas con `WITH NO SCHEMA BINDING`, para que el orden de despliegue no las
  rompa.
- Tablas pequenas en `DISTSTYLE ALL`, con la justificacion escrita.
- **Paridad real <-> mock** en todo SP que se toque. El mock se genera por
  sustitucion de fuentes y debe regenerarse identico.
  **CUALES TIENEN ESPEJO Y CUALES NO, que es donde se falla:**
  `sp_ordenamiento_preparar_insumos_edf` **SI** tiene su `_mock`; los cuatro
  `sp_ordenamiento_scoring_*_edf` y `sp_ordenamiento_consolidacion_edf`
  **NO** -- el mock reutiliza los reales. Anadir una columna al insumo real
  y no al espejo tumba la bateria entera en el primer ciclo con
  `column "..." does not exist`, y pasa `validar.sh` sin una queja porque es
  un error semantico, no de sintaxis. Ya se pago (SLCOPRBA-1355). El
  `diff` de la rama tocada entre los dos archivos tiene que salir vacio.

## Trampas de Redshift ya pagadas

- `generate_series` es **leader-node only** -> usar `bdm_stage.mock_numeros`.
- `REGEXP_*` exige patrones **literales**, no derivados de columna.
- `EXISTS` no vale en la lista del `SELECT` (en el `WHERE` si).
- `UPDATE ... FROM`: el destino **no admite alias**.
- `CAST(fecha AS INTEGER)` no existe -> `(anio-1900)*10000 + mes*100 + dia`
  con `DATE_PART`.
- `CASE`/`COALESCE` no mezclan INTEGER y VARCHAR.
- **Todos los `LISTAGG` del MISMO `SELECT` comparten `WITHIN GROUP`** (por
  `SELECT`, no por sentencia). Es lo que tumbo el job #341.
- `LISTAGG(DISTINCT ...)` no convive con `COUNT(DISTINCT ...)` en el mismo
  `SELECT`.
- `COUNT(DISTINCT)` no vale como funcion de ventana -> `MIN()/MAX() OVER`.
- `REPLACE(x, NULL, '')` devuelve **NULL**.
- `SUM()` sobre cero filas devuelve **NULL**, no 0 -> guarda `COUNT(*) = 0`
  primero, y `COALESCE` despues. Sin eso, un criterio vacio sale PASSED.
- **Subconsulta escalar en la proyeccion, y `EXISTS` correlacionado dentro de
  ella: Redshift las RECHAZA**, no es que sean poco fiables:
  `XX000: This type of correlated subquery pattern is not supported due to
  internal error`. Y el error salta en EJECUCION, no al crear el
  procedimiento. **TERCER PUNTO CIEGO DEL BANCO**, hermano de `DELTA` y del
  `RAISE`: PostgreSQL las ejecuta sin una queja, de modo que la bateria local
  dio verde y el tablero salio 12 de 15 -- y Redshift tumbo el job
  DEV/DATABASE #407 en `NOV-UB-14`. La salida es **materializar los conteos**
  en una tabla de apoyo y unirla con `CROSS JOIN`; un `LEFT JOIN` contra un
  `SELECT DISTINCT` sustituye al `EXISTS`. Es lo que ya hacia el evaluador del
  Ordenamiento y lo que no aplique aqui.
- El `DISTKEY` tiene que ser una columna de la **lista del SELECT**, no un
  alias (job #315).
- El `CAST` de la primera rama de un `UNION ALL` fija el tipo del nodo.
- **`ORDER BY ... DESC` pone `NULLS FIRST` por defecto** (Teradata hace lo
  contrario). Escribir `NULLS LAST` explicito.
- **`DELTA` es palabra reservada en Redshift** -- viene de los codificados
  `DELTA` / `DELTA32K` -- **y en PostgreSQL no lo es**. Un `AS delta` pasa el
  banco entero sin una queja y Redshift lo rechaza al desplegar:
  `42601: syntax error at or near "delta" in context "(g.delta"`. Tumbo el job
  DEV/DATABASE #366 en el archivo 73 de 74. Es el punto ciego del banco en
  estado puro, y por eso `validar.sh` lleva ahora el chequeo 8, que barre la
  familia entera (`RAW`, `ENCODE`, `TOP`, `TAG`, `PERCENT`, `SYSDATE`,
  `DISTKEY`, `SORTKEY`, `LZO`, `BYTEDICT`, `MOSTLY13`...).
- **El `RAISE` de Redshift admite VARIABLES, no expresiones.** La gramatica
  es `RAISE level 'format' [, variable [, ...]];` y una funcion en la lista
  de argumentos es un error de **sintaxis** en el propio `CREATE`:
  `42601: syntax error at or near "NULLIF"`. PostgreSQL si admite cualquier
  expresion ahi, de modo que el banco la ejecuta sin una queja: **segundo
  punto ciego del banco**, hermano de `DELTA`, y en el mismo sitio -- tumbo
  el job DEV/DATABASE #367 en el archivo 74 de 74, el siguiente al que mato
  al #366. La salida es mover la expresion al `SELECT` que alimenta la
  variable, que es SQL normal. `validar.sh` lleva el chequeo 9, que une cada
  sentencia `RAISE` hasta su `;`, descarta la cadena de formato (lleva
  parentesis propios) y falla si queda un `(` en la cola.
- `CREATE OR REPLACE PROCEDURE` **difiere la SEMANTICA, no la SINTAXIS.**
  *(Esta linea decia antes, en redondo, que "no compila el cuerpo: los errores
  salen en la primera invocacion". El job #366 lo desmiente a medias, y el
  #367 lo confirma: su error de sintaxis salto en el `CREATE` sin que el
  procedimiento llegara a invocarse nunca.)*
  Una tabla o columna que no existe si espera a la primera invocacion; un
  error de sintaxis salta en el propio `CREATE`. La consecuencia buena: un
  deploy verde de `pgm` SI garantiza que los 116 cuerpos parsean en Redshift.
- **UNA GUARDA POR RANGO CASTEA, Y POR TANTO NECESITA SU PROPIA GUARDA POR
  LONGITUD. Esta familia ha mordido DOS veces y la segunda fue el arreglo de la
  primera (D-DEMO-01, 2026-11-18).** QA #176 tumbo la Regla 3 con
  `Overflow (Integer valid range -2147483648 to 2147483647)` y se arreglo
  anadiendo `AND CAST(<texto> AS BIGINT) <= 2147483647` para comprobar si el
  valor cabia en INTEGER. En DEMO, lote `20261112`, **revento esa guarda**:
  `Overflow (Long valid range -9223372036854775808 to 9223372036854775807)`
  -- "Long" es BIGINT -- porque el regex `'^[0-9]+$'` no acota la longitud y
  **`numero_puerta` tampoco tiene tope**: el `UNION` de
  `v_xpm_direccion_fisica` deja los VARCHAR sin castear a proposito -- *"al
  unir dos VARCHAR Redshift ensancha solo"* --, de modo que la rama del
  datashare (`standardizednumeropuerta`) llega con el ancho que traiga; solo la
  otra, `direccion_fisica_generada` que escribe la R2, esta acotada a
  `VARCHAR(50)`. *(Esta linea decia `VARCHAR(50)` en las dos ramas y era
  falsa.)*
  **MEDIDO EN DEMO el 2026-11-18** sobre `v_xpm_direccion_fisica`, 1.535.723
  filas: `max_digitos` **53**, fuera de INTEGER **137**, fuera de BIGINT
  **119**. Las 119 son literalmente el `Long` del error, no una inferencia, y
  los 53 digitos pasan de `VARCHAR(50)`, asi que ese valor viene del datashare
  y no de la R2. La guarda descarta 137 puertas de 1,5 M: **0,009%**.
  **La forma correcta no castea**, porque `LEN` no puede desbordar y con `<= 9`
  el maximo es 999.999.999, que cabe siempre en INTEGER:
  `CASE WHEN LEN(x) BETWEEN 1 AND 9 THEN CAST(x AS INTEGER) END`.
  Cierra el Long de hoy y el Integer de QA #176 a la vez.
  **Y LA GUARDA VA EN OTRA RAMA DEL `CASE`, nunca en el mismo `AND`** que la
  expresion que protege: el orden de evaluacion de los operandos de un `AND` no
  esta garantizado, de modo que en `:155` el centinela convivia con lo que
  reventaba. La forma que SI aguantaba es
  `sp_unificacion_r2_construir_diccionario_complementos.sql:87`.
  **Eran DOCE sitios con la forma proscrita y la correcta se habia usado en UNO
  de doce** (`citycode`, `02_vistas_insumo_edf_views.sql:155`), con el
  comentario de al lado diciendolo ya. Corregidos los doce: tres de
  `numero_puerta` en pgm (escenario, espejo y evaluador), cuatro y tres en las
  vistas de strct (`contacttype`, `standardizeddanecode`,
  `counterpartyidnumber`) y dos en el diagnostico de dt. **El ancho va a 9 en
  todas y no uno por dominio**: estrechar a 5 el DANE cambiaria el
  comportamiento de valores que hoy funcionan, y el trabajo de este commit es
  parar un overflow, no apretar dominios.
  **EL BANCO NO PODIA VERLO, Y NO POR EL MOTOR SINO POR EL DATO**: la bateria
  siembra puertas de dos digitos (`seed_mock_matriz_r3.sql:259-275`), de modo
  que la rama no se ejercita ni en principio. Lo cierra el **chequeo 12 de
  `validar.sh`**, que FALLA ante la forma proscrita y AVISA de los otros 18
  casts de texto a entero sin guarda de longitud.
  **Dos latentes de los doce merecian la correccion aunque no hubieran saltado:**
  `standardizeddanecode` sale del MISMO lote de columnas de estandarizacion que
  acaba de llegar, y `counterpartyidnumber` alimenta `id_buro_suscriptor`, que
  es lo que cuenta `numero_entidades_reportan` y lo que decide
  `sector_financiero` -- si desborda no cae una regla, caen las tres.
  **Y la secuencia del fallo tiene una leccion propia:** R1 y R2 pasaron porque
  **no castean** la puerta, la arrastran como texto; R3 es la primera que la
  convierte. Un dato nuevo revela el defecto en la primera etapa que lo toca,
  no en la que lo trae.
- **`IF EXISTS` NO PROTEGE DEL TIPO EQUIVOCADO, Y ES SIMETRICO EN LAS DOS
  DIRECCIONES (2026-11-24, despliegue manual a DEMO).** `DROP TABLE IF EXISTS`
  sobre una VISTA da `42809: "x" is not a table / HINT: Use DROP VIEW`, y
  `DROP VIEW IF EXISTS` sobre una TABLA da el espejo exacto. **`IF EXISTS` solo
  calla el "no existe", nunca el "no es de ese tipo".** Medido en el banco, las
  dos direcciones.
  `04_vistas_insumo_ordenamiento_edf_views.sql:69-79` llevaba los dos juegos
  --- cuatro `DROP TABLE` y cuatro `DROP VIEW` del MISMO nombre --- con un
  comentario que solo contemplaba la mitad: *"DROP TABLE primero. Si el objeto
  es TABLE, DROP VIEW falla"*. Cierto, y al reves tambien.
  **La consecuencia es que ese archivo NO ERA IDEMPOTENTE**, que es lo que lo
  hace grave: en un ambiente limpio la primera corrida no existe nada y los
  nueve `DROP` son no-op; **la SEGUNDA los encuentra ya como VISTA y revienta
  en el primer `DROP TABLE`**. Es justo el modo de fallo del doble DPLY de
  Jenkins, y en DEV no se veia porque ahi siguen siendo TABLAS de una version
  anterior.
  **Arreglado quitando los cuatro `DROP TABLE`, no reordenando**: la auditoria
  de las siete tablas muertas (1.219 -> 1.157) ya saco a `bdm_datos.insumo_*`
  del paquete como TABLA, de modo que **hoy no hay un solo `CREATE TABLE` de
  esos cuatro nombres en los cuatro paquetes** y su `DROP TABLE` solo podia
  acertar en DEV y QA. Verificado con un barrido: la clase son exactamente esos
  cuatro objetos y ningun otro.
  **Y deja un latente en DEV/QA**: ahi siguen siendo TABLAS, asi que
  `RevSQL/04_rollback_vistas_insumo_ordenamiento.sql:6-9`, que solo hace
  `DROP VIEW`, fallaria con el espejo del error. No bloquea DEMO ni PROD.
  **La regla que queda: un `DROP` idempotente de verdad en Redshift no existe
  en DDL puro.** Si un nombre puede ser tabla o vista segun el ambiente, o se
  decide el tipo de una vez y se borra el otro `DROP`, o hace falta leer
  `pg_class.relkind` desde un procedimiento. Nunca los dos `DROP` seguidos.
- **`VALUES` COMO CONSTRUCTOR DE TABLA NO EXISTE EN REDSHIFT, Y ES EL QUINTO
  PUNTO CIEGO DEL BANCO (2026-11-24, despliegue manual a DEMO).**
  `WITH x (a,b) AS (VALUES ('p','q'), ...)` es sintaxis de PostgreSQL: el banco
  lo ejecuta sin una queja y Redshift lo rechaza con
  `42601: syntax error at or near "VALUES"`, senalando `LINE 2: VALUES`.
  **Esa firma se lee mal:** el cliente reporta la linea donde EMPIEZA la
  sentencia (la 314 en el caso real) y Redshift cuenta desde el principio de
  esa sentencia, de modo que los dos numeros no cuadran y se busca en el sitio
  equivocado. El `VALUES` real estaba en la linea **9**.
  Lo pago `99_validacion_inventario.sql`, el inventario de los 273 objetos.
  **La salida es `SELECT ... UNION ALL SELECT ...`**, con el `CAST` explicito
  en la PRIMERA rama, que es la que fija el tipo del nodo -- trampa ya
  documentada mas arriba. Es ademas la forma que el paquete ya usa y que esta
  desplegada: la siembra de `nov_config` en `40_ddl_nov_config.sql:83-87`.
  **Los otros cuatro puntos ciegos eran del MOTOR o del DATO; este es de
  DIALECTO puro**, hermano de `DELTA` y del `RAISE`: SQL valido en PostgreSQL
  que Redshift no tiene. `validar.sh` no lo caza hoy.
- **UN NOMBRE DE COLUMNA SE DERIVA DE SU DDL, IGUAL QUE UN NUMERO SE DERIVA DEL
  LEGADO (2026-11-24).** `99_validacion_inventario.sql` leia
  `nov_export_control.filas_totales` y la columna se llama **`registros_total`**
  (`41_ddl_nov_export_control.sql`). Me lo invente en vez de abrir el DDL, que
  es la misma clase de error que copiar el conteo del dominio vecino.
  **Y lo que lo hace util anotarlo: ese archivo no lo ve NADIE de lo que
  tenemos montado.** No esta en `deploy.par`, asi que el banco no lo compila, y
  `validar.sh` no lo caza porque es un error semantico, no de sintaxis -- la
  misma ceguera que ya se pago al anadir una columna al insumo real y no al
  espejo. Lo unico que lo detecta es ejecutarlo contra el ambiente.
  Barrido hecho sobre el archivo entero: **es la UNICA sentencia que nombra
  columnas** de una tabla nuestra; las demas son `COUNT(*)`.
- **UN INVENTARIO ESCRITO A MANO NO MIDE EL PAQUETE: HAY QUE DERIVARLO DE LOS
  `CREATE`/`DROP`, Y SIMULANDO EL ORDEN DE `deploy.par` (2026-11-24).**
  `99_validacion_inventario.sql` decia **273** objetos y el paquete deja
  **279** (109 tablas + 34 vistas + 136 rutinas). Dos defectos, en las dos
  direcciones:
  - **sobraba uno**: `bdm_datos.relacion_persona_ubicacion` la crea
    `01_ddl_ordenamiento.sql:30` y la BORRA `04_vistas_insumo_ordenamiento_edf_views.sql:71`,
    sin re-crearla. Habria salido FALTANTE para siempre -- un rojo falso, que
    es peor que no medir;
  - **faltaban siete** tablas reales: `catalogo_divipola_cabecera`, los dos
    `diccionario_*` de `bdm_datos`, `mock_cuenta`, `mock_comportamiento_cta`,
    `mock_numeros` y `bdm_stage.relacion_persona_ubicacion`.
  **Por eso el estado final solo se sabe simulando el despliegue**: un objeto
  puede nacer en la entrada 18 y morir en la 23, y un `grep` de `CREATE` no lo
  ve. Hoy la lista se genera recorriendo los cuatro paquetes en orden y
  quedandose con el ultimo `CREATE`/`DROP` de cada nombre.
- **Y EL BANCO ES MAS ESTRICTO QUE REDSHIFT EN LOS NOMBRES LARGOS: CUARTA FORMA
  (las otras tres estan en `banco/README.md`).** PostgreSQL trunca los
  identificadores a **63 bytes** y Redshift admite **127**, de modo que
  `sp_unificacion_mock_r2_esc1_complemento_vacio_esc2_substring_complemento`
  (72) y su hermano sin `mock` (67) salen **FALTANTE en el banco y existen en
  Redshift**. No es un defecto del paquete: es el motor local recortando.
- **Un literal mas largo que su columna es un `[REDSHIFT:112]`**, y
  `CREATE TABLE IF NOT EXISTS` lo esconde: si la tabla ya existe con la columna
  ancha de una version anterior, el `INSERT` pasa en DEV y falla en el primer
  despliegue sobre ambiente limpio. Encontrado asi con la evidencia de `R2-07`
  (688 caracteres contra `VARCHAR(500)`), que nunca llego a desplegarse.
- **Una comilla simple sin escapar dentro de un literal del catalogo de
  criterios deja la tabla VACIA, y NADA de lo que corremos lo caza.** Pasa al
  redactar una `evidencia` o un `enunciado` que cita un valor -- la etapa
  `'preparar'`, la columna `'bloqueado'` -- dentro de una cadena que ya va
  entre comillas simples. `validar.sh` da OK: las comillas vienen en pares y
  el balance cuadra. El conteo de objetos del banco da OK: verifica que la
  tabla **existe**, no que tenga filas. Y la fase no se marca en rojo.
  **Lo unico que lo detecta es contar las filas despues de desplegar**, y
  conviene hacerlo siempre que se toque un catalogo:
  `SELECT COUNT(*) FROM bdm_datos.cert_criterio_ord;`. Costo una vuelta
  entera al cablear la Fase 1 (SLCOPRBA-1355). La salida es no citar valores
  entre comillas en esos textos, o doblarlas.

## Lecciones numeradas (estaban dispersas en cabeceras)

| # | Leccion |
|---|---|
| #5 | `deploy.par` y `rollback.par` con paridad de lineas |
| #7 | Framework Batch: 6 params VARCHAR obligatorios |
| #9 | `.par` en UTF-8 sin BOM y en orden inverso |
| #10 | Redshift no soporta `DROP FUNCTION IF EXISTS`; usar firma exacta y asumir el fallo si no existe |
| #11 | Firma exacta del Framework Batch, en ese orden |
| #12 | Redshift no soporta `DROP PROCEDURE IF EXISTS` |
| #13 | `NONATOMIC` en toda la cadena de `CALL` |
| #14 | El `DROP` debe repetir la firma **exacta** del `CREATE`, incluido el `INOUT` |

*(#1-#4, #6 y #8 no estan citadas en ningun archivo del repo: se perdieron.)*

## Antes de empujar

```
./validar.sh
```
Chequea ASCII, BOM, `$$` y parentesis balanceados, simetria de los `.par`, que
toda entrada tenga su archivo, `WHERE` en `UPDATE`/`DELETE`, `LISTAGG` con el
mismo `WITHIN GROUP` por `SELECT`, las reservadas de Redshift como
identificador (8), los `RAISE` con expresiones (9), **las subconsultas en la
lista de un `SELECT` (10)**, la simetria de objetos `SQL/` <-> `RevSQL/` (11) y
**las guardas por RANGO sobre un cast de texto a entero (12)**. Sale distinto
de cero si algo falla.

**El 12 es el CUARTO punto ciego del banco y el primero que no es del motor,
sino del DATO** (D-DEMO-01): la bateria siembra puertas de dos digitos, asi que
la rama que revento en DEMO no se ejercita ni en principio. FALLA ante
`CAST(<texto> AS BIGINT) <= 2147483647` -- la forma que existia en doce sitios y
en los doce estaba mal -- y AVISA de los otros 18 casts de texto a entero sin
guarda de longitud, que no son todos defecto: la mayoria de los 57 que hay en el
paquete estan acotados por construccion (16 son una fecha renderizada a texto).

El 10 cierra la terna de los puntos ciegos del banco: `DELTA` -> 8, `RAISE` ->
9, subconsulta correlacionada en la proyeccion -> 10. **Es AVISO y no falla**:
una subconsulta no correlacionada ahi es legitima y se usa. Lleva la cuenta de
parentesis y solo mira las que abren entre un `SELECT` y su `FROM`, de modo que
`FROM (SELECT ...)`, `JOIN (SELECT ...)` e `IN (SELECT ...)` del `WHERE` no
avisan.

**Y LA TERCERA CIFRA DEL TITULAR NO SON FAILED, QUE ES LO QUE TODO EL MUNDO
SUPONE (2026-10-30).** `50|50|0`, `45/44/1` y `26/25/1` son
`alcance | certificados | pendientes`, y `pendientes` es un cajon de sastre:
**todo lo que no es `PASSED` ni `NO_APLICA`**
(`validacion_certificacion_51.sql:76-85`, `_ord.sql:28-39`, `_nov.sql:45-62`).
Hoy el desglose es:

| Titular | El 1 de la tercera cifra | Que es |
|---|---|---|
| Ordenamiento `45/44/1` | `F4-EMA-03`, **REVISION_MANUAL** | decision funcional abierta: el RF dice que `EMA025` es ratio de recencia y el legado dice que es la LONGITUD DEL BUZON (`sp_cert_evaluar_criterios_ord_mock.sql:1743-1744`). **No entra en la suma del score** |
| Novedades `26/25/1` | `NOV-UB-05`, **SIN_DATO** | el `INNER JOIN` con la gestion de registro esta portado; el mock no siembra ese estado (`sp_cert_evaluar_criterios_nov_mock.sql:186-188`) |

**CERO FAILED en los tres**, y el gate solo cuenta FAILED
(`sp_cert_asercion_final.sql:92-133`): **un build verde ya es la prueba de que
no falla ninguno**. Los BLOQUEADO estan deliberadamente FUERA del alcance
contado, no dentro de esa cifra.

**Y EL ALCANCE DE ORDENAMIENTO SE QUEDO EN 45 DE 90.** El `WHERE` del titular
(`validacion_certificacion_ord.sql:37-39`) cuenta solo `FASE4` + `CA_FUNC` mas
nueve transversales y **excluye FASE1, FASE2 y FASE3** -- 29 criterios que hoy
ya estan certificados sobre mock. **El titular SUBESTIMA lo certificado.** No se
ensancho a la vez que la pagina porque mueve el tablero y el gate de
Ordenamiento sigue apagado (`run_cert_asercion_final.sql:35-36` llama solo
`UNIFICACION` y `NOVEDADES`); encenderlo pide primero verde en Redshift real.

**El catalogo son 189 y no hay que estimarlo:** 51 + 90 + 48
(`13_ddl_cert_criterios.sql:101`, `20_ddl_cert_criterios_ord.sql:120`,
`33_ddl_cert_criterios_nov.sql:91`). **`docs/CERTIFICACION_ACEPTACION_QA.md`
esta desfasado** -- su Resumen va por 183 y 115, y llama "no portada" a F1-F3 --
y lleva ya el aviso dentro. Las consultas que lo regeneran, y el detalle de los
que no cumplen, en `dt/docs/framework_batch/criterios_estado.sql`.

## Como responder en este proyecto

Corto, claro y contundente. Quien lee necesita decidir, no leer.

- **La conclusion primero**, en negrita. Luego la evidencia.
- **Tablas** en vez de prosa cuando hay mas de dos cosas que comparar.
- **Maximo 15 lineas**, salvo entregables (un plan, un informe, un documento).
- **Cita `archivo:linea`** al afirmar algo del codigo. Una afirmacion sin cita
  es una hipotesis, y hay que decir que lo es.
- No recapitular lo ya dicho. No narrar lo que se va a hacer: hacerlo y
  reportar.
- No enumerar opciones que no se van a tomar. Recomendar una.
- Nada de disculpas ni de rumiar errores propios: corregir en una linea y
  seguir.
- Un hallazgo son tres lineas: **que** es, **donde** esta, **que impacto**
  tiene. Si hay varios, tabla.

Y lo que mas importa en este proyecto: **si una afirmacion anterior resulta
falsa, corregirla en cuanto se sepa, sin preambulo.** Ha pasado ya con el gate
que se creia que tumbaba el build y no lo hacia.

## Ordenamiento: lo que el mock NO puede ejercitar

Cuatro limites estructurales, descubiertos auditando la cadena de siembra. No
son defectos a corregir: son el motivo por el que ciertos criterios se quedan
en SIN_DATO, y conviene no volver a investigarlos.

| Limite | Causa | Consecuencia |
|---|---|---|
| `sector_financiero` vale **0 siempre** | su catalogo se carga de la vista REAL del datashare (`02_catalogos_ordenamiento.sql:16`) y no tiene variante mock | `DIR010FI` y `EMA016` quedan clavadas en la categoria minima |
| `coincidencia_geo` esta **fijado al literal 0** | `preparar_insumos_edf.sql:303` | solo afecta a `TEL020`, que **no entra en la suma del score** ni en el legado (`Caracteristicas.txt:2830-2834`) ni en nuestro port: sin impacto en el ranking |
| ~~No existe `'POSPAGO'`~~ **CAIDA (SLCOPRBA-1355)** | no era un limite del mock: `CEL019` no mira `'POSPAGO'` en el legado, es `MAX(V_Tipo_Cuenta_Ord.Valor)` (`Caracteristicas.txt:112`). El catalogo de 44 pesos ya esta cargado | ninguna. `CEL019` esta portada y certificada por el ARQ 85 |

**CUATRO caracteristicas salieron de esa tabla al leer el legado
(SLCOPRBA-1355).** Ninguna estaba donde decia estar:

| Decia | Dice el legado | Cita |
|---|---|---|
| `CEL014` clavada por `'POSPAGO'` | cuota de la ventana `> 24` sobre `Total_Reportes_24m` | `Caracteristicas.txt:2450-2453` |
| `CEL017` clavada por `sector_financiero` | cuota de `(12, 24]` sobre `Total_Reportes_24 - _12` | `:2459-2463` |
| `TEL017` clavada por `sector_financiero` | cuota de reportes `'RES'` sobre `Total_Reportes_Telefono` | `:2296-2299` |
| `TEL010` constante por `coincidencia_geo` | cuota de la ventana `<= 12` sobre `Total_Reportes_12` | `:2972-2977` |

Eran invenciones nuestras, no limites del mock, y las cuatro son portables hoy
sin datashare. Las dos de CEL liberaron **165,97 puntos de beta** (124,48 +
41,49).

**Y luego cayeron DOS MAS, que es lo que cierra la familia.** `CEL019` y
`EMA021` tampoco estaban bloqueadas: estaban **mal**. No les faltaba dato,
calculaban otra cosa, y ese numero entraba en la suma con beta completa.

| | Hacia | Dice el legado | Cita |
|---|---|---|---|
| `CEL019` | `% de filas con tipo_cuenta = 'POSPAGO'` | `MAX(V_Tipo_Cuenta_Ord.Valor)` sobre las cuentas del celular | `Caracteristicas.txt:112` |
| `EMA021` | `COUNT(*)` | banderas 50/25/12/8/5 por tipo de cuenta, maximo 100 | `:235` |

Las dos estan portadas y certificadas (ARQ 85 y ARQ 86): **299,79 puntos de
beta** que estaban midiendo ruido. Lo que las desbloqueo no fue el datashare
sino leerlas: `location.val.accounttype` ya venia en `xpm_location`, una de
las 19 columnas de las que solo leiamos cuatro. El volcado de
`V_Tipo_Cuenta_Ord` (44 filas) llego despues y solo hacia falta para `CEL019`.

**Tres trampas que costaron el rato y conviene no volver a pagar:**

1. **`MAX(tco.valor)` no lleva `COALESCE`.** El fallo de catalogo da NULL, las
   tres ramas del `CASE` de categoria evaluan UNKNOWN y la fila cae al
   `ELSE 0`: categoria **cero**. Un `COALESCE(..., 0)` la metaria por
   `WHEN cel019 < 35 THEN 1` y regalaria 46,68 puntos a cada celular sin
   cuenta.
2. **La asimetria del `'23'` en `EMA021` es del legado.** Cuatro de sus cinco
   ramas castean a INTEGER; la del 23 compara la cadena cruda. Se porta
   literal.
3. **Un fallo de catalogo es invisible.** "Sin cuenta", "tipo ausente del
   catalogo" y "tipo de peso minimo" terminan los tres en categoria 0, sin
   error y sin perder la fila. El catalogo no trae los tipos 17, 25, 26, 34,
   37, 50 y 51, y el datashare entrega justo `'17'`, `'34'` y `'51'`.

**`CEL019` topa en categoria 3 y divide por 4**, de modo que aporta como mucho
el 75% de su beta. Es defecto del legado y se porta tal cual. **`CEL006` tiene
el mismo defecto** (`caracteristicas_lf.txt:333-338`); las otras nueve del
canal llegan a 4, incluidas las binarias `CEL015`, `CEL017` y `CEL023`, que
saltan 1 -> 4 a proposito. La convencion se entendia y estas dos se escaparon:
si se abre ticket, van juntas.

**Y TEL tiene sus propios contadores por ventana**, al contrario de lo que
afirma el commit `630284f`: `REC_STAGE.calculo_total` (`:1674-1690`) define
`Total_Reportes_3/6/12` por `(Cod_Pin_Persona, Id_Buro_Persona)`. No hay `_24`
ni `_24m` y no se llaman `NUM_TOTAL_REPORTE*`, que es por lo que una busqueda
por ese nombre no da con ellos.

**Moraleja, que es la que importa:** una caracteristica que sale constante en el
mock no prueba que le falte un catalogo. Antes de anotarla como limite
estructural hay que leer su formula en el legado. De las tres filas de esta
tabla, dos cayeron enteras y la tercera se quedo sin consecuencia.

### Dos trampas al sembrar arquetipos de Ordenamiento

**Las fechas tienen que ser relativas, no literales.** El insumo calcula
`meses_reporte` con `DATEDIFF(month, fecha, CURRENT_DATE)`, asi que un literal
significa una cosa hoy y otra el mes que viene: **el score deriva con el
calendario** y un criterio que hoy pasa falla solo. Usar
`DATEADD(month, -N, CURRENT_DATE)` y elegir N lejos de los umbrales de ventana
(3, 6, 12 y 24 meses).

**`score_ordenamiento` no se trunca nunca.** Su unica limpieza es
`DELETE ... WHERE id_buro_persona IN (stg_ord_personas_alcance)`. Un arquetipo
sembrado fuera de la ventana del watermark conservaria para siempre el score de
la primera corrida. Sembrar con `fecha_relacion_persona_ubicaci = '2026-03-01'`,
que es el watermark y el predicado es inclusivo.

### Criterios que miden deltas, no scores absolutos

Los arquetipos del Ordenamiento (ARQ 80..84, banda `9800000..9849999`) se
certifican por la **diferencia de score entre las dos filas de cada persona**,
nunca por el valor absoluto. El delta es exactamente
`(diferencia de categoria / divisor) * beta` y es inmune a todo lo que las dos
filas comparten: la fecha, el catalogo financiero, el numero de reportes y el
de direcciones. Un score absoluto depende de las cuatro cosas y el criterio se
caeria solo.

### La auditoria de los 42 buckets: que quedo bloqueado y por que

Auditados los cuatro canales contra `Caracteristicas.txt` (SLCOPRBA-1355).
**Los 42 umbrales y los 42 divisores COINCIDEN**, rama por rama y operador
por operador, incluido el `/3` singular de `TEL019` y los heterogeneos de DIR
(2, 3, 4, 5 y 6). Lo que divergia eran formulas, y en EMA las cuatro
categorizaciones. Corregidos 618 puntos de beta. Lo que **no** se puede
tocar, para no volver a investigarlo:

| Bloqueado | Por que | Puntos |
|---|---|---|
| `DIR034FI` | el legado suma un **importe**, `CO00END005` (`:2589`); es de la Fase 2 | 90,32 |
| `DIR050TO` | grano por direccion y medida `CO00MOR037/038 > 0` (`:3119-3125`): Fase 2 | 75,48 |
| ~~`DIR010FI` y `DIR013OT`~~ **DIVISOR PORTADO (2026-10-20)** | el divisor del legado excluye `'NO VALIDA'` (`:1950-1954`); ya lo hace, con la gestion que sale del score de estandarizacion (D-EDF-12). Queda el numerador, que depende del `Sector` | 137,21 |
| `TEL023` y `CEL020` | el legado usa `Cod_Suscriptor`; nosotros `id_buro_suscriptor`, que es cubeta de hash | ruido hasta F2 |

**El divisor de DIR YA ESTA PORTADO (2026-10-20), y no con el heuristico.**
La gestion de las direcciones sale del score de la libreria de
estandarizacion de EDF (`contactAsStandardizedScore`): `>= 0.80` VALIDA, menor
NO VALIDA, sin score NULL, que cuenta como valida igual que en el legado
(`02_vistas_insumo_edf_views.sql`, `descripcion_gestion_registro`;
`sp_ordenamiento_scoring_dir_edf.sql`, `cnt_reportes_validos`). En el mock no
hay score y el tablero no se mueve. En DEV solo el tipo 8 trae score; las
direcciones de suscriptor llegaran con score cuando EDF publique el de ICBDIR.
*Lo que sigue es el motivo por el que NO se uso el heuristico, y sigue en pie:*
`descripcion_gestion` no existia en el lado de direcciones: la unica que hay
(`preparar_insumos_edf.sql:362-365`) se deriva del heuristico *"son >=7
digitos numericos?"*, y `stg_insumo_direccion` ni siquiera sale de esa rama
-- viene de `stg_rpu_post_unificacion` (`:252`). Aplicarla marcaria
`'NO VALIDA'` a **todas** las direcciones, el divisor caeria a 0 y las dos
caracteristicas irian a categoria 0 en el universo entero. Seria cambiar un
error por uno peor.

**Tres cosas estructurales que no son buckets y tambien estan bloqueadas:**

1. **Falta el filtro `WHERE CO01TEL022_cat > 0` del ranking de TEL**
   (`:1213`). No es "falta una linea": `TEL022` solo es no-NULL si hay una
   ciudad con `COINCIDENCIA = 1`, y `coincidencia_geo` esta clavado al
   literal 0 (`preparar_insumos_edf.sql:369`). **Portarlo hoy dejaria el
   canal TEL vacio.** Espera a que GEO entregue coincidencia.
2. **Falta la sobrescritura a `999999` por CONTACTABILIDAD en CEL**
   (`:2907`): un celular verificado (`Severidad_ = 1 AND Severidad2_ = 1 AND
   Descripcion_Fuente = 'CONTACTABILIDAD'`) va **siempre primero** en el
   legado. No cambia puntos, cambia el ranking entero. Necesita
   `VstgUbiContactabilidad`, que no esta en el datashare.
3. **`descripcion_gestion` es una sintesis nuestra** y no el estado de
   gestion por reporte del legado. Afecta a cinco de las diez de TEL que
   suman. Es insumo, no scoring.

### El grano de TEL: la llave es el TELEFONO, y YA ESTA PORTADA

**Esta seccion se ha corregido TRES veces. Las dos primeras versiones decian
cosas distintas y las dos estaban mal; la tercera decia que la llave correcta
"hay que rehacerla", y para entonces ya estaba rehecha. Lo de abajo esta
verificado en el codigo y en datos de Redshift real (job DEV/DATABASE #370).**

En el canal TEL del legado, la columna `Direccion_Fisica` **no contiene una
direccion: contiene el numero de telefono.** La prueba que no admite lectura
alternativa es el nombre del divisor: `REC_STAGE.Calculo_Meses2`
(`Caracteristicas.txt:2252-2262`) agrupa por
`(Cod_Pin_Persona, Id_Buro_Persona, Direccion_Fisica)` y llama al resultado
**`Total_Reportes_Telefono`**. El canal EMA lo hace explicito con un alias:
`TML.Direccion_Fisica as Email` (`:2764`).

**Y nosotros agrupamos por el telefono, que es lo correcto.**
`sp_ordenamiento_scoring_tel_edf.sql:76` agrupa por
`(id_buro_persona, t.telefono)`; la direccion entra como `MIN(...)` de
arrastre. Lo confirman tres cosas independientes:

- los datos de DEV: el canal da `lugar_max = 2`, o sea **rankea de verdad**;
- los ARQ 89 y 90, que miden deltas **entre dos telefonos de la misma
  persona** y estan en PASSED;

**`lugar_max` NO PRUEBA QUE EL RANKING DISCRIMINE, Y LA PAGINA DE NEGOCIO LLEGO
A AFIRMARLO (2026-10-30).** Mide cuantas filas tiene esa persona en ese canal,
nada mas. Abierto el ranking de **291** celulares de QA: solo **ocho** puntajes
distintos, y **279 de los 291 comparten el mismo** (`521,7842`). El orden dentro
de ese bloque lo decide el desempate, no el score. **No es defecto del port** --
el dueno es el MUNICIPIO DE ACHI (NIT 811.154.757) y sus 291 celulares son sedes
con los mismos reportes--, pero la afirmacion era falsa y se corrigio.

**Y los DIEZ rankings mas largos de QA son NUEVE NIT y UN CC**, lo que cierra la
otra pregunta: el filtro de bloqueo **no saca a todas las empresas**, y las que
pasan son justo las que producen los rankings largos.

**La medida correcta es `COUNT(DISTINCT score)` por ranking**, no `MAX(lugar)`.
Consulta en `dt/docs/DESGLOSE_TRES_VERTIENTES.md`. Tercera medida de
observabilidad que se equivoca en esta bitacora, tras los padres del #310 y el
hermano sin sellar de la brecha R2.

**Y LA MEDIDA BUENA DICE QUE SI DISTINGUE (2026-10-30).** Sobre TODOS los
rankings de QA, no sobre los veinte mayores: **CEL 93,3%** de puntajes
distintos, EMA 76,6%, TEL 73,3%, **DIR 60,3%**. CEL, que en la muestra sesgada
salia el peor con 3,1%, es el mejor del universo. **Una hipotesis mia murio
aqui**: de esa muestra habia deducido que CEL y TEL no discriminaban y lo habia
atado a sus dos piezas de ranking bloqueadas; era casualidad.

**DOS SESGOS QUE HAY QUE TENER PRESENTES AL VOLVER A MEDIR ESTO:**
el porcentaje **baja solo con la longitud** del ranking aunque el modelo sea
perfecto (DIR promedia 12,2 datos por ranking y CEL 4,9, de modo que 60,3 y 93,3
no son comparables entre si); y **el ranking se ejercita en una MINORIA** -- de
57.813 personas de QA solo 2.276 tienen mas de una direccion y 1.050 mas de un
celular --, asi que el valor del Ordenamiento esta en acertar el lugar 1, no en
ordenar 291 sedes.

**Cuarta medida de observabilidad equivocada en esta bitacora**, y la primera por
MUESTRA y no por formula: una muestra elegida por el extremo de una variable no
mide la poblacion. Las otras tres son los padres del #310, el hermano sin sellar
de la brecha R2 y el propio `lugar_max`.

**Y SEIS DE LAS 47 BETAS SON NEGATIVAS, de modo que UN SCORE NEGATIVO ES
CORRECTO.** Medido al abrir el ranking mas largo de TEL en QA, cuyo ultimo
puesto vale **-45,6398**: `CO01TEL003` -130,40, `CO01EMA014` -130,80,
`CO01EMA003` -106,96, `CO01TEL002` -81,50, `CO01DIR009` -51,61 y `CO01EMA017`
-30,56 (`02_carga_betas_ritm5226589.sql:19,20,43,52,53,68`). Son penalizaciones
de la calibracion oficial RITM5226589, no un signo invertido del port. Queda
escrito porque un negativo a la vista invita a abrir un ticket que no hay que
abrir.

**LAS CUATRO ESCALERAS DE RANKING, medidas en QA el 2026-10-30** (los cuatro
duenos son entidades, no personas): DIR reparte **158** datos en **56** puntajes
distintos, EMA 82 en 8, TEL 227 en 17 y CEL 291 en 9. **DIR afina incluso en el
peor caso**; TEL y CEL colapsan en un bloque de 199 y 279 puestos empatados,
que son sedes con reportes identicos. Detalle en
`dt/docs/DESGLOSE_TRES_VERTIENTES.md`.


- la auditoria de los 11 buckets del canal (SLCOPRBA-1355), que ademas
  encontro los tres granos conviviendo bien: persona para TEL001/006/010,
  telefono para TEL017/019, maximo-entre-telefonos para TEL023/025.

No queda nada que rehacer aqui. Detalle en
`docs/AUDITORIA_SEMANTICA_ORDENAMIENTO_F4.md`.

**Moraleja, que es la que vale para toda esta bitacora: una seccion que
afirma que algo esta roto envejece peor que el codigo.** Antes de abrir
trabajo a partir de una nota, leer el SP.

### `sector_financiero` no es un catalogo provisional: hoy es ruido

La fila de la tabla de arriba dice por que vale 0 en el mock. Lo que faltaba
saber es que **en produccion tampoco significa nada**.
`02_catalogos_ordenamiento.sql:12-17` lo carga como
`CASE WHEN id_buro_suscriptor >= 901 THEN 1 ELSE 0 END`, y
`02_vistas_insumo_edf_views.sql:326-333` define `id_buro_suscriptor` como un
`COALESCE` cuyo **ultimo recurso** es
`MOD(ABS(FNV_HASH(pin || ':' || ci.id)), 9998) + 1`. Para todo reporte sin
`counterpartyidnumber`, el sector sale de una cubeta de hash. Y la misma columna
alimenta `EMA015`, que hace `COUNT(DISTINCT id_buro_suscriptor)`: cuenta cubetas
de hash como si fueran suscriptores.

El `Sector` del legado toma valores en `{CO, CC, RE, FI, OT}` con grano **por
cuenta** (`PRO_ORD_CTA_TOTALES_PERSONAS_2.sql:378-396`,
`PRIMARY INDEX (Cod_DW_Cta)`). Una bandera 0/1 no distingue `'FI'` de `'OT'`.
Matiz favorable: **diez de las once ramas dependen solo del `cod_suscriptor`**,
no de la cuenta; solo `portafolio = 'CO'` necesita el tipo de cuenta. Con el
`cod_suscriptor` de seis digitos se reproduciria casi todo sin esperar a F2.
Detalle y peticion en `docs/PETICION_DATASHARE_F1_F3_ORDENAMIENTO.md`.

### La clave de particion del ranking NO es una divergencia

El legado particiona por `(Id_Buro_Persona, Cod_Pin_Persona)` en los cuatro
canales (`Caracteristicas.txt` `:72` EMA, `:79` CEL, `:88` DIR, `:105` TEL) y
nosotros solo por `id_buro_persona`. **Pero son la misma llave**:
`02_vistas_insumo_edf_views.sql:22-23` define
`id_buro_persona = FNV_HASH(xpm.pin)` y `cod_pin_persona = CAST(xpm.pin AS BIGINT)`.
Una es el hash de la otra, asi que particionar por el par es equivalente y
nuestro port es fiel. No hay nada que corregir.

Lo unico que deja: el par solo difiere **cuando `FNV_HASH` colisiona**, y ahi el
nuestro fusionaria dos personas en un ranking. Es el riesgo del gate de colision
que se documento en `01d_ddl_direccion_generada.sql:54` y nunca se construyo.
Queda en la bitacora, no es trabajo abierto.

## Fase 1 del Ordenamiento: certificada, y seis de ocho (SLCOPRBA-1355)

**NO ES UN PORT: ES UNA RE-ESPECIFICACION, y conviene no volver a abrirlo.**
Los 46 pasos de `PRO_ORD_MATERIALIZA_BTT` / `_REC` detectan el delta con
`bdm_mtdat.MetadataCargaLog` y `dbc.tables`, plomeria de Teradata sin
contraparte en Redshift. El equivalente **ya existia**: el alcance por
`p_lote` / `p_watermark` de `sp_ordenamiento_preparar_insumos_edf.sql:36-67`.
Lo que faltaba no era codigo de negocio, era **poder medirlo**.

**LA PIEZA NUEVA ES EL CENSO, y existe por un motivo concreto:**
`sp_ordenamiento_drop_staging_edf` borra `stg_ord_personas_alcance` al final de
cada corrida, de modo que cuando el evaluador corre el universo ya no existe.
`ord_alcance_censo` (+ `mock_ord_alcance_censo`, `12_ddl_ord_control.sql:109`)
guarda una fila por corrida con lo que los ocho criterios necesitan.

| Pieza | Donde | Para que |
|---|---|---|
| `ord_alcance_censo` + espejo mock | `strct/12_ddl_ord_control.sql` | una fila por corrida |
| `stg_ord_alcance_origen` | los dos `preparar_insumos` | por que rama entro cada persona |
| El censo y los residuales | los dos ciclos, en la etapa `cleanup` | se escribe antes del drop; los residuales, despues |
| ARQ 96 (banda `9960000`) | `seed_mock_matriz_ord.sql` | la persona que NO cambia |

**`stg_ord_alcance_origen` ES TABLA APARTE Y NO UNA COLUMNA DEL ALCANCE.** Una
persona puede entrar por las dos ramas; con el origen dentro, el
`SELECT DISTINCT` dejaria de dar una fila por persona y **cada INNER JOIN de
los insumos se multiplicaria**. Es el mismo fan-out que ya se pago al derivar
la clase de ubicacion de `v_xpm_contacto_canal`. Nadie la une: la lee solo el
censo.

**RESULTADO: SEIS PASSED, DOS BLOQUEADO, CERO FAILED.** `NO_IMPLEMENTADO` del
tablero de Ordenamiento baja de 102 a 78 y `PASSED` sube de 131 a 148 -- cuadra
exacto, 8 criterios por 3 fases. Unificacion `174`, Novedades `63` y los 15
arquetipos de `CA-F03` con su delta intacto: **radio de impacto cero**.

**LOS DOS QUE NO PASAN NO SON UN DEFECTO DEL ALCANCE: FALTAN COLUMNAS.** El
legado detecta **seis** tipos de cambio y nuestro alcance cubre **dos** -- la
ventana por `fecha_relacion_persona_ubicaci` y la unificacion por lote/fecha.
Los otros cuatro no dejan rastro temporal que una ventana pueda pescar:
`bdm_stage.ubicacion_estandarizada` no tiene fecha ni lote, `bloqueado` es una
bandera sin fecha, y no hay tabla de cuentas. Por eso `F1-01` y `F1-08` salen
**BLOQUEADO y no FAILED**: es trabajo de modelo, no un predicado que falte.
`F1-01` se desbloquea solo cuando la Fase 2 traiga `bdm_stage.mock_cuenta`; el
evaluador ya tiene su rama y no hay que tocarlo.

**Y EL `NULL` DE LAS CUATRO COLUMNAS `por_*` ES DELIBERADO.** `NULL` dice "no
hay senal con la que medir"; `0` diria "la busque y no habia". Esa diferencia
**es** la evidencia de `F1-08`, y un censo que pusiera 0 en las cuatro mentiria
igual que un DELTA en cero -- la leccion de `NOV-UB-12`.

**ARQ 96 ES EL PRIMER ARQUETIPO QUE CERTIFICA UNA AUSENCIA.** Los ARQ 80..95
se siembran todos con `fecha = 2026-03-01`, que es el Watermark, y el predicado
es inclusivo: los dieciseis entran en todas las corridas y ninguno puede decir
que pasa con una persona que el DELTA **no** debe tocar. El 96 va a
`2026-01-15`, estrictamente anterior y **no nula** -- una fecha nula lo meteria
igual por `OR fecha IS NULL` --, y sin unificacion. Medido: 100 sembradas, 0
entraron en los dos DELTA. Lleva **una sola direccion por persona** a proposito:
con dos formaria un grupo de empate en DIR y moveria `grupos_con_empate`, que
ya esta medido.

## Fase 2 del Ordenamiento: diez de diez, y el clasificador grande

**CERRADA SOBRE MOCK: los diez `F2-01..10` en PASSED en las tres fases, cero
FAILED.** Con ella el tablero de Ordenamiento se queda **sin un solo
`NO_IMPLEMENTADO`**: baja de 45 a 0 y `PASSED` sube de 173 a 217. Unificacion
`174`, Novedades `63` y los 15 arquetipos de `CA-F03` con su delta intacto:
**radio de impacto cero**, igual que en F1 y F3.

**ERA LA MAS CARA DE LAS TRES, NO LA MAS BARATA**, al reves de lo que decia la
bitacora antes de leer el legado. No porque falte dato -- en mock se siembra --
sino porque el clasificador es grande: `Portafolio` es un `CASE` anidado de
**179 lineas** (`PRO_ORD_CTA_TOTALES_PERSONAS_2.sql:304-375`) sobre **nueve**
columnas, de las que solo teniamos `cod_suscriptor`. No confundirlo con
`Portafolio_Nuevo` (`:376-389`), que son veinte lineas, da ONCE valores y ya
estaba portado.

| Pieza | Donde |
|---|---|
| Semillas de cuenta y comportamiento | `strct/02a_ddl_bdm_stage_insumo_mock.sql`: `mock_cuenta` (14 columnas) y `mock_comportamiento_cta` |
| Contrato real, en stub de cero filas | `strct/04_vistas_insumo_ordenamiento_edf_views.sql`: `v_xpm_cuenta` y `v_xpm_comportamiento_cta` |
| Tabla de hash | `strct/12_ddl_ord_control.sql`: `cuenta_atributo_hash` + espejo mock |
| El port | `pgm/sp_ordenamiento_cuentas_{edf,mock}.sql`, etapa `cuentas` de los dos ciclos |
| Arquetipo | ARQ 99, banda `9990000`, cuatro segmentos |

**~~EL CONTRATO REAL VA EN STUB DE CERO FILAS~~ FALSO DESDE EL 2026-10-21: LAS
DOS VISTAS YA LEEN EL DATASHARE.** Esta nota decia que `v_xpm_cuenta` y
`v_xpm_comportamiento_cta` se declaraban contra
`bdm_stage.mock_numeros WHERE 1 = 0`, honrando la decision de
`MAPEO_DESBLOQUEO_DATASHARE_ORDENAMIENTO.md:184-188` de no escribir sobre
`xpm_bestaccounts` hasta verificar su llave. **La llave se verifico y las dos
vistas se reescribieron**: hoy arrancan de
`ds_dba_rncr_batch.edf_views.xpm_bestaccounts` y de
`xpm_bestaccounts_val_frequentbehaviour`
(`04_vistas_insumo_ordenamiento_edf_views.sql:262`, `:339`), y el propio
encabezado del archivo lo dice -- *"ESTA VISTA DEVOLVIA CERO FILAS A PROPOSITO
Y YA NO"*. No queda un solo `mock_numeros` en ese archivo.
**La consecuencia que importa: la Fase 2 ya no es solo mock.** De los 94
campos que el calculo lee del datashare, **19 son de cuentas** y entran por
estas dos vistas. El catalogo completo, campo por campo y con la etapa que lo
consume, esta en `dt/docs/datashare/CAMPOS_EDF_QUE_CONSUME_RECONOCER.md`.
**Cuarta nota envejecida de esta bitacora**, y la misma moraleja: una seccion
que afirma que algo esta bloqueado envejece peor que el codigo.

**LA VENTANA DE 12 MESES ES POR CUENTA, NO GLOBAL.** El ancla es la
`fecha_nov` de **cada** cuenta (`PRO_ORD_CTA_TOTALES_PERSONAS.sql:93`), de modo
que son tantas ventanas como cuentas. Portado como
`DATEADD(month, -12, c.fecha_nov)`. El tercer segmento del ARQ 99 siembra
comportamiento **dentro y fuera** a proposito: sin las dos fechas el criterio
no afirma nada -- la leccion de `NOV-AE`.

**Y LA RAMA BTT DEL ALCANCE ENTRO CON ELLA, QUE ERA EL RIESGO DEL COMMIT.**
`PRO_ORD_MATERIALIZA_BTT` mete al universo a quien le cambio una **cuenta**, y
nuestro alcance no lo hacia. Hoy es la tercera rama de
`stg_ord_alcance_origen` en los dos `preparar_insumos`, con valor `CUENTA`.
Ensancha el universo del DELTA, asi que se midio igual que el filtro de bloqueo
de F3: **600 personas entran por esa rama y `CA-F03` sigue 15/15** en las tres
fases. Con ella `F1-01` pasa de BLOQUEADO a PASSED en los dos DELTA -- en FULL
sale SIN_DATO porque ahi la rama no se evalua -- y `F1-08` sube de **2 a 3 de
los 6** tipos de cambio del legado.

**EL ERROR QUE COSTO UNA VUELTA: PONER LA RAMA Y NO LEERLA.** Anadi la rama
BTT y no conecte el censo, de modo que `por_cuenta` seguia en NULL y `F1-01`
seguia BLOQUEADO **citando un motivo ya falso** -- que no habia tabla de
cuentas. Un censo que no mide deja un criterio mintiendo con cara de correcto.

**TRES CRITERIOS TRANSVERSALES SE MOVIERON SOLOS, Y UNO NO.** `RG-06` y
`CA-T01` (hash MD5 de 32 caracteres) pasan a PASSED: las dos tablas de hash
existen y las miden `F2-07` y `F3-04`. **`RG-04` sigue BLOQUEADO, pero por otra
razon**: ya no por falta de fase, sino porque el contrato de cuenta no trae
razon ni fecha de bloqueo (`V_Razon_Bloqueo`, `PRO_ORD_CTA_ATRIBUTOS:298`, del
Bloque A del datashare). El bloqueo de DIRECCIONES si esta y lo certifica
`F3-01`.

**Y LO QUE NO SE ENCIENDE: el Ordenamiento sigue fuera de
`sp_cert_asercion_final`.** `run_cert_asercion_final.sql` llama solo con
`UNIFICACION` y `NOVEDADES`. Un FAILED en un `F2-*` **no tumba el build
todavia**, igual que no lo tumbaba un `F4-*`. Encenderlo es otra decision y
pide primero verde en Redshift real, que es la condicion que ya se cumplio
para Novedades en el #409.

## Fase 3 del Ordenamiento: nueve de once, y dos hallazgos del legado

**LA TABLA DE HASH ES INSERT-ONLY, Y ESO CAMBIA UN CRITERIO.** El legado tiene
DOS versiones del mismo paso: `PRO_ORD_FINAL_UBIC_DIRECCIONES`, con el `UPDATE`
**comentado**, y `PRO_ORD_FINAL_UBIC_DIRECCIONES1`, con el `UPDATE` vivo. El
comentario que lo desactiva no es basura de edicion: *"Por solicitud de Experian
se deja en comentario esta parte del codigo Puesto no se va a necesitar"*
(`FINAL_UBIC_DIRECCIONES.sql:216`), y **la misma frase esta en
`FINAL_CTA_ATRIBUTOS.sql:200`**, que es la tabla de hash de la Fase 2. Dos
archivos, la misma decision: es una peticion real del negocio. Ademas solo el
primero lleva entrada de mantenimiento (2018-09-26).

Se porta la version sin `UPDATE`. **`F3-06` dice "los registros modificados se
deben actualizar" y esa rama es codigo muerto en el AS-IS**, igual que
`NOV-UB-13` y `NOV-UB-15`: el criterio se evalua contra la paridad REAL -- el
cambio deja una SEGUNDA fila con el hash nuevo y la anterior no se toca -- y no
contra una conducta que Teradata no ejecuta. **No es prueba cerrada**: el `CALL`
vive en la malla, que no esta en el material entregado. Si aparece, se revisa.

**Y EL ORDENAMIENTO NO FILTRABA BLOQUEADAS.** El catalogo ya lo decia en redondo
-- *"NO existe filtro de bloqueo en el Ordenamiento de Redshift"* -- y nadie lo
habia medido: las 100 del ARQ 59 llegaban al hash y al scoring. Corregido en los
dos `preparar_insumos`. **Va como `NOT EXISTS` y no como
`COALESCE(bloqueado,0)=0`**, porque el legado usa un anti-join
(`Prc_Ordenamiento2.sql:1122-1126`) que excluye el `cod_dw_persona_ubic`
ENTERO. En el mock da igual -- el id es unico --, en el datashare no: 568.657
filas para 142.067 ids. Es la misma distincion que ya costo una divergencia en
la etapa 1 de Novedades. Medido: `CA-F03` sigue con los 15 arquetipos en su
delta, de modo que sacar las bloqueadas **no movio el scoring**.

**`F3-09` Y `F3-10` NO ESTAN EN EL LEGADO.** Buscados `ICBDIR` y `'NO VALIDA'`
en los 13.826 renglones de `dt/docs/legado_ordenamiento_f1_f3/`: cero
coincidencias. Los dos enunciados salen del RF y la regla 4 dice que manda el
codigo. (`'NO VALIDA'` si existe, pero en `Caracteristicas.txt`, que es la Fase
4 y otro grano: el divisor de `DIR010FI` y `DIR013OT`.) Quedan BLOQUEADO: sin
saber que columna lleva la fuente ni cual la validez, un filtro nuestro seria
una divergencia disfrazada de criterio cumplido.

**Tres cosas de implementacion que conviene no volver a descubrir:**

| Que | Por que |
|---|---|
| El `MD5` no puede leer el alias `concatena` de su propio `SELECT` | el legado escribe `rec_vista.hash_md5(concatena)` referenciando la columna de al lado; Teradata lo resuelve y Redshift **no**. Misma trampa que `FLAG_OP` (`Novedad.sql:8392-8396`). El concatena va en subconsulta |
| De las 12 columnas del concatena, 9 llevan dato y 3 el centinela `'0'` | se quedan **en su sitio y en su orden** para que el dia que el dato exista el hash cambie en una linea y se vea en el diff. **La gestion de registro entro el 2026-10-20** (score de estandarizacion, D-EDF-12; sin score sigue en `'0'` y el hash del mock no cambia). Faltan tipo de cuenta (Fase 2), barrio, departamento |
| La llave del anti-join son CUATRO columnas; la de la entidad, TRES | `F3-07` nombra tres. El hash es la cuarta, la que decide si la COMBINACION es nueva. Confundirlas haria que una direccion cambiada no se registrara |

**LOS ARQUETIPOS VAN EN PAREJA Y POR ESO SON DOS.** `ARQ 97` cambia de texto
antes del DELTA2 (lo hace el paso 3b del e2e) y tiene que acabar con **dos**
hashes; `ARQ 98` no cambia nunca y con **uno**. Con solo el que cambia no se
distingue "registro el cambio" de "reinserta en cada corrida"; con solo el que
no cambia no se prueba que detecte nada. Los dos se siembran en el Watermark
`2026-03-01` -- el predicado es inclusivo -- para que entren en todas las
corridas, que es lo contrario del `ARQ 96`, sembrado fuera a proposito. **El
cambio es del TEXTO, nunca de la fecha**: mover la fecha mide la ventana, que
es `F1-04`; aqui se mide que el hash reaccione a un atributo.

## El Framework Batch contra dato real: como se lanza, y el bloqueo que lo para hoy

**EL DESTINO `RECONOCER` ESTA COMENTADO EN EL TERRAFORM DE DEV.** Esta escrito
y esta inactivo (`tf_fw_dynbtch_chief/develop/terraform.tfvars:79-89`), de modo
que `pipeline: RECONOCER` no resuelve y el Builder cae al default
`ALPHA` (`src/dynamicBatchBuilder/domain/services/redshift_target_resolver.py:37`), que apunta a `dba_batch` en la
cuenta `651706752126` -- donde nuestros SP **no existen**. El sintoma seria
`procedure bdm_datos.sp_unificacion_ciclo does not exist`, y el arreglo no esta
en estos tres repos: es descomentar, que el rol remoto exista en
`647096294147` y un `terraform apply` sobre `develop`.

**Lo que NO es el problema, para no volver a investigarlo:** el cross-account
si esta soportado. `src/dynamicBatchBuilder/domain/services/step_function_definition_builder.py:263,290-291` resuelve
el `assume_role_arn` y lo inyecta como `state["Credentials"]`.

**EL NOMBRE DEL ARCHIVO ES EL QUE LLEVA LOS PARAMETROS, Y LA CARPETA ELIGE EL
YAML.** No hay un campo de configuracion: todo sale del nombre, via
`FILE_NAME_PATTERN` y `FOLDER_PATTERN` (`src/dynamicBatchMainBatchInitiator/domain/constants.py:5-6`).

| Trozo de `reconocerfullval1-20261028-2610.val` | Slot | Parametro | Resuelve a |
|---|---|---|---|
| `reconocerfullval` | 4 | `in_nemotecnico` | **MODO = FULL** |
| `1` | 1 | `in_solicitud` | no se usa |
| `20261028` | 5 | `in_id_facturacion` | **LOTE** |
| `2610` | 6 | `in_fecha_ejecucion` | **FECHA = 2026-10-01** |

La carpeta `PE1353/` es la que produce el `product_id`, y el Builder busca la
definicion como `f"{product_id}.yml"` (`src/dynamicBatchBuilder/handler.py:63`): por eso el YAML va en
la **raiz** del bucket de definiciones y el `.val` dentro de la carpeta.
Los nombres de los dos buckets salen de `trunk/locals.tf:159,162`
(`<stage>-<cuenta>-<project_name>-dynamic-batch-{source,definition}-repository`).

**DOS PARSERS COMPARTEN LA MISMA REGEX Y REPARTEN LOS GRUPOS DISTINTO**, que es
la trampa de este diseno: el Initiator descarta el grupo 3
(`dynamicBatchMainBatchInitiator/domain/parsers.py:38`) y el Builder lo lee como
`billing_id` (`dynamicBatchBuilder/domain/parsers.py:37`). Una lectura del
Initiator sola hace creer que el LOTE no viaja.

**EL MNEMOTECNICO DECIDE EL MODO POR LO QUE CONTIENE, NO POR IGUALDAD.**
`bdm_datos.fw_resolver_param` (`pgm/.../12b_fn_fw_resolver_param.sql`) mira
`DELTA` primero, luego `FULL`, y si solo termina en `VAL` da **FULL** por
defecto. De modo que entre una corrida FULL y una DELTA **lo unico que cambia es
el nombre del archivo**: `reconocerfullval...` contra `reconocerdeltaval...`.
Ni el YAML ni el SP se tocan.

**~~PERO LA VIA REAL SOLO HA CORRIDO EN FULL~~ EL DELTA CON DATO REAL YA
CORRIO (2026-12-13), Y DESMINTIO QUE SEA MAS BARATO.** Esta nota decia que
"el DELTA con dato real nunca ha corrido" y que la razon estructural de que
fuera mas barato era que el FULL trunca `unificacion_direccion` y el DELTA no.
**Lo primero ya es falso y lo segundo esta medido al reves.** Detalle en la
seccion "El primer DELTA con dato real" de este mismo archivo.

Lo que sigue en pie es COMO se dispara, que es lo unico que no cambio:

- **El watermark NO esta acotado por lote.** Se lee como
  `MAX(watermark_nuevo) WHERE estado = 'completado'`
  (`16_sp_unificacion_ciclo.sql:160-169`), de modo que un DELTA disparado desde
  el Framework con SU lote si ve la frontera que dejo el FULL. **Medido el
  2026-12-13**: el DELTA del lote `20261213` leyo el `2026-10-31` que dejo el
  FULL del `20261216`, sin acotar por lote y sin dano.
- **Un DELTA detras del FULL sobre dato que no se movio mide EL SUELO**, no la
  eficiencia: sin cambios en origen solo entra la rama `fecha IS NULL` mas lo
  fechado EXACTAMENTE en la frontera. Es `NOV-UB-12` otra vez -- un DELTA en
  cero no prueba que no haya cambios --, asi que son dos cifras con etiqueta
  distinta y nunca una. La cifra CON cambios necesita que el datashare se
  mueva, y eso no lo controlamos nosotros.

**Dos trampas de nombre ya pagadas en DEV:** `[\D]+` no admite digitos antes de
`val` (`reconocer1val` no casa), y la fecha es **YYMM y no MMYY** -- `0826` da
cadena vacia porque el mes 26 no existe.

**EL PARALELISMO DEL FRAMEWORK YA ESTA PUESTO: LOS CUATRO CANALES DE SCORING
CORREN A LA VEZ (2026-11-16).** Esta seccion decia que "no sirve para esta
cadena" y que los cuatro canales no se podian exponer "desde el YAML". Era
cierto hasta que se escribieron los wrappers. Hoy `PE1353.yml` son **CINCO
niveles** y el 3 lleva cuatro ramas.

| Candidato | Estado |
|---|---|
| Unificacion -> Ordenamiento -> Novedades | **No.** Ordenamiento lee la salida de Unificacion y Novedades filtra por el `orden_prioridad` que escribe Ordenamiento |
| R1 -> R2 -> R3 dentro de Unificacion | **No.** Es *starvation by design*: cada etapa lee `ind_unificacion = 'N'` y sella lo que resuelve |
| Los cuatro `sp_ordenamiento_scoring_*_edf` | **HECHO.** Nivel 3 del YAML, cuatro ramas simultaneas |
| Los seis dominios de Novedades | **Se puede y NO esta hecho.** `actividad_economica` e `info_basica` tienen CERO referencias a `stg_nov_ubica_etapa_9`; `ubi_agregada` (13), `contactabilidad`, `punto_interes` y `movilidad` si. Y `movilidad` ademas hace `JOIN bdm_datos.mat_info_basica` (`sp_novedades_movilidad_edf.sql:90`). Admite dos sub-niveles |

**LO QUE LO BLOQUEABA ERA LA FIRMA, NO LA DEPENDENCIA.** El Builder renderiza
SIEMPRE un `CALL` de seis argumentos posicionales
(`step_function_definition_builder.py:93`) y los cuatro scoring estan declarados
`sp_ordenamiento_scoring_dir_edf()`, **sin parametros**
(`sp_ordenamiento_scoring_dir_edf.sql:4`): puestos en el YAML tal cual dan
`procedure does not exist`. La salida son **seis wrappers en `bdm_stage`** con la
firma del Framework, mismo patron que los de GEO -- `sp_ordenamiento_preparar`
(nivel 2), los cuatro `sp_ordenamiento_scoring_{dir,tel,cel,ema}` (nivel 3) y
`sp_ordenamiento_cerrar` (nivel 4). `pgm` pasa de **116 a 122** entradas.

**`sp_ordenamiento_ciclo` NO SE TOCO**, y es deliberado: lo siguen usando
`deploy.par`, la bateria mock y la via manual. Los wrappers **reparten** sus
etapas, no las reescriben; el cuerpo es corte literal.

**LO QUE AUTORIZA EL PARALELISMO ES QUE LAS PARTICIONES SON DISJUNTAS**: cada
canal borra solo la suya antes de insertar --
`DELETE FROM score_ordenamiento WHERE canal = 'DIR' AND id_buro_persona IN (...)`
(`sp_ordenamiento_scoring_dir_edf.sql:22-24`, y `:15-17` en los otros tres). Y el
insumo sobrevive entre ramas porque las `bdm_tempo.stg_*` son tablas
**PERMANENTES**, no `TEMP` (`sp_ordenamiento_preparar_insumos_edf.sql:43`).

**LA TRAZA DE CONTROL SE CONSERVA ENTERA, Y ES REQUISITO, NO ADORNO.**
`ord_control` sigue con **una** corrida por lote -- la abre el nivel 2 y la
cierra el nivel 4 --, `ord_control_etapa` con las **NUEVE** etapas y sus
literales de siempre, y `ord_alcance_censo` con su fila escrita en `cleanup`
**antes** del drop del staging, que es de lo que dependen `F1-01..08`. Los
niveles 3 y 4 recuperan la corrida **por LOTE**
(`MAX(corrida_id) WHERE estado = 'enproceso' AND lote = ?`), porque `corrida_id`
es variable local y **cada nivel del Framework es otra sesion del Data API**. Si
una rama del nivel 3 cae, cierra la corrida como `fallido` ella misma: sin eso
se quedaria en `enproceso` para siempre y envenenaria el `MAX(corrida_id)` de la
corrida siguiente.

**EL RIESGO ABIERTO ES DEL MOTOR, NO DE LA LOGICA, Y ES HIPOTESIS:** cuatro
transacciones concurrentes escribiendo la MISMA tabla `score_ordenamiento`
pueden dar `1023 Serializable isolation violation`, porque Redshift detecta el
conflicto a nivel de TABLA aunque las filas no se solapen. Si aparece, el
repliegue **no toca codigo**: se emparejan los canales en dos niveles de a dos en
el YAML. **El banco encadena los cinco niveles en verde, pero el banco NO
paraleliza: ese verde no dice nada sobre el 1023.** Es un punto ciego nuevo, de
la misma familia que `DELTA` y el `RAISE`.

El ahorro son ~25 s sobre una cadena de 263 s. El valor de la corrida esta en
probar que el Framework alcanza el cluster y que los seis parametros llegan
bien, no en el tiempo.

Los archivos de la prueba estan en `dt/docs/framework_batch/`.

## El UNLOAD a S3: cuarto proceso, en OTROS TRES REPOS (SLCOPRBA-1820)

**NO ESTA EN ESTOS REPOS Y ESA ES LA PRIMERA TRAMPA.** Despues de Novedades,
un cuarto proceso hace `UNLOAD` de las siete `mat_*` a S3 en **CSV HEADER
GZIP** y escribe un CTL `7_tablas_finish.json`. Los CSV disparan la carga a
**DynamoDB** y al Redshift productor. Vive en:

| Repo GitHub (`Chief-Spark/`) | Clon Bitbucket | Subtarea | Rama de Bitbucket | Archivos |
|---|---|---|---|---|
| `a_rcncr_ln_rdshft_strct_chief` | `a_rcncr_ln_rdshft_strct` | **SLCOPRBA-1900** | `feature/SLCOPRBA-1900-strct_v2` | **6** |
| `a_rcncr_ln_rdshft_pgm_chief` | `a_rcncr_ln_rdshft_pgm` | **SLCOPRBA-1901** | `feature/SLCOPRBA-1901-pgm_v2` | **8** |
| `a_rcncr_ln_rdshft_dt_chief` | `a_rcncr_ln_rdshft_dt` | **SLCOPRBA-1902** | `feature/SLCOPRBA-1902-dt_v2` | **4** |

**El paquete es `deploy/redshift/SLCOPRBA-1820/`, no `SLCOPRBA-1353`**, y el
nombre de GitHub lleva sufijo `_chief` mientras el clon de Bitbucket no. En
GitHub la rama de desarrollo es `claude/happy-einstein-k6okvc` en strct y pgm,
pero **dt vive en `main`**: no tiene rama de desarrollo, de modo que su
traslado sale de `github/main`.

**EL EXPORTADOR YA LLEVA LA FIRMA DEL FRAMEWORK Y NO NECESITA WRAPPER.**
`bdm_datos.sp_novedades_exportar_7_tablas` declara los seis VARCHAR, al
contrario que los cuatro scoring del Ordenamiento. Es el **nivel 6** de
`PE1353.yml`, detras de Novedades porque lee las siete `mat_*` que Novedades
acaba de dejar. **Y es la unica dependencia externa de ese YAML**: si el
paquete 1820 no esta desplegado, el nivel 6 muere con
`procedure ... does not exist` y el resto de la cadena ya habra corrido.

**EL DELTA ERA FALSO Y SE ARREGLO (2026-11-17).** `v_modo` aparecia en seis
sitios -- validacion, firma, `run_id`, control y CTL -- y **en ninguno era un
predicado**: un DELTA bajaba las ~363.000 filas enteras igual que un FULL y lo
unico que cambiaba era el nombre de la carpeta. Hoy:

- **frontera propia** en `nov_export_control` (`watermark_anterior` /
  `watermark_nuevo`), leida `WHERE estado = 'completado' AND ambiente = ?`.
  **Acotada por ambiente**, que es justo lo que a `nov_control` le falta;
- filtro `fecha_actualizacion > frontera`, con **`>` estricto y no `>=`**: el
  inclusivo de Unificacion hace que lo fechado en la frontera reentre en todos
  los DELTA para siempre (`ventana_en_la_frontera`), y no se hereda;
- **bootstrap** copiado de `16_sp_unificacion_ciclo.sql:180-185`: sin frontera
  previa fuerza FULL aunque se pida DELTA, y lo marca. Sin eso el primer DELTA
  tras un despliegue limpio exportaria **cero** y el CTL diria que todo esta
  al dia;
- **`mat_info_movilidad` sin filtro a proposito**: es de eventos y su SP la
  trunca en cada corrida, de modo que su contenido YA es el delta;
- `contactabilidad` y `punto_interes` filtran por la tabla **hija**, nunca por
  `mat_info_ubicacion`: una ubicacion vieja con contacto nuevo se perderia.

**LO QUE AUTORIZA EL DELTA ES EL CONTRATO DEL CONSUMIDOR, NO EL LEGADO.** En el
legado **no hay UNLOAD**: las unicas coincidencias de `unload` / `s3://` caen
en `Redshift_PROTOTIPO_no_es_evidencia/`. **La regla 4 no aplica aqui**, es
diseno nuevo, y lo decide que DynamoDB haga **UPSERT por `pk`/`sk`**
(confirmado por el usuario, 2026-11-17).

**RIESGO ABIERTO, Y NO ES CODIGO: CON DELTA + UPSERT UN BORRADO ES INVISIBLE.**
Si una fila desaparece de una `mat_*`, el delta no la menciona y Dynamo la
conserva para siempre. El AS-IS lo resolvia reconstruyendo
(`111.BTQ:817-836`, `DELETE ... ALL` antes de cargar). Salidas: un **FULL
periodico** que reconcilie, o un **tombstone** en el CTL. Decision del equipo
del consumidor, planteada y no cerrada.

**Y UN DEFECTO PREEXISTENTE ANOTADO Y NO CORREGIDO:** `run_id`
(`<YYYYMMDDTHH24MISSZ>_<MODO>`) **colisiona dentro del mismo segundo** -- la
tabla no tiene PK y el `UPDATE ... WHERE run_id = ?` del cierre tocaria las dos
filas.

**ESTOS TRES REPOS NO TIENEN `validar.sh` NI BANCO.** El DELTA esta probado
**contra PostgreSQL con el SP real** (sin frontera -> FULL con bootstrap y 15
filas; con una fila nueva -> 1 fila y la frontera avanza; FULL explicito -> las
16), pero **no hay verde de Redshift real**: eso no es una certificacion. El
barrido de la clase D-DEMO-01 si esta hecho y sale **limpio** en los tres.

**EL TRASLADO SE PAGO UNA VEZ, Y ES EL MODO DE FALLO QUE LA BITACORA YA
DESCRIBIA.** El remoto `github` no existia en el clon de Bitbucket, el
`git checkout github/<rama> -- deploy/redshift` fallo, y como PowerShell no
encadena con `&&` el `commit` y el `push` siguientes **subieron el borrado**:
la rama `feature/SLCOPRBA-1823-str-unload` quedo con **cero** archivos bajo
`deploy/redshift`. **El `git ls-files` del medio dio 0 y ahi habia que parar.**
De ahi el orden definitivo: `git remote -v` y `git fetch github <rama>`
**primero**, y el `git rm -r --cached` **solo** cuando el fetch ha funcionado.
Esa rama quedo abandonada por decision del usuario y el trabajo se rehizo
sobre las `_v2`.

**Y SE PAGO UNA SEGUNDA VEZ, POR LO QUE EL TRASLADO NO COPIO (job
DEV/DATABASE #801, 2026-11-18).** Esos comandos llevan `deploy/redshift` y
nada mas, y la regla de esta bitacora es que el traslado lleva
`deploy/redshift/` **y `.jenkins.yml`**. El de la rama de Bitbucket venia asi:

```yaml
global:
  application: null
  type: null
  tech: database
  language: redshift
```

**`application` ES el nombre de la base** -- `dba_rncr_batch`, el mismo de
`tf_fw_dynbtch_chief/develop/terraform.tfvars:79-89` --, de modo que el driver
abrio una base llamada literalmente `null`:

```
3D000:FATAL:  database "null" does not exist
```

**ESA FIRMA ES DE PARAMETROS DE CONEXION, NO DE SQL, y conviene leerla asi
antes de abrir un script.** El paquete paso entero -- `[REDSHIFT:419]`
detectado, `[BITBUCKET:414]`, `[REDSHIFT:236] errores=0` y **`[REDSHIFT:152]`
onboarding ENCONTRADO** -- y murio en el primer `SQLDriverConnect`: cero
sentencias y DEV intacto. Los dos `[REDSHIFT:112]` de los RevSQL y el
`[REDSHIFT:330]` del snapshot `DDL_1` son **el mismo fallo tres veces**. **No
confundirlo con el `[REDSHIFT:156]`**, que dice exactamente que falta; este no
dice nada.

**Y EL `jobConfig` DEL LOG NO IMPRIME LAS CLAVES NULAS**, de modo que el
sintoma visible es una AUSENCIA -- `global` sin `application` ni `type` -- y no
un `null` a la vista. Es lo unico que se ve sin abrir el archivo.

**UN REPO DE BITBUCKET PUEDE TRAER EL `.jenkins.yml` CON LAS CLAVES EN
`null`**: existe, el pipeline lo lee, elige correctamente el pipeline de
DATABASE y falla mucho mas tarde y en otro sitio. Es la hermana de la
plantilla de Terraform de los `DB_DS_*`.

**EL PUNTO DE PARADA DEL TRASLADO, que va SIEMPRE entre el `checkout` y el
`commit`:** `git show :.jenkins.yml`. Si no sale `application: dba_rncr_batch`
con el `type`/`order` del repo (`struct`/1, `program`/2, `data`/3), no se
commitea. Mismo patron que el `git ls-files` que habria evitado subir el
borrado.

**Y LAS TRES RAMAS `_v2` YA ESTAN VERIFICADAS CONTRA BITBUCKET (2026-11-25).**
Medido por **hash de arbol**, que es el unico valor que zanja "Bitbucket es
identico a GitHub": un conteo de archivos coincide por casualidad, un hash no.

| Rama de Bitbucket | Sale de | `rev-parse <rama>:deploy/redshift/SLCOPRBA-1820` |
|---|---|---|
| `feature/SLCOPRBA-1900-strct_v2` | `claude/happy-einstein-k6okvc` | `7aa1a4fa0fc5c29c6ced5b1da61ff176cc3ff460` |
| `feature/SLCOPRBA-1901-pgm_v2` | `claude/happy-einstein-k6okvc` | `dc9dc94d25bdf3cd4d0af0d2caecbff73018f18d` |
| `feature/SLCOPRBA-1902-dt_v2` | **`main`** | `f72c2e0cdc119532b9ed4ab4e796e5fb28821491` |

**Y OJO A LA RAMA DE ORIGEN, PORQUE `main` NO ES LO BUENO EN strct NI EN pgm.**
Cada uno tiene **un** commit en `claude/happy-einstein-k6okvc` que `main` no
tiene, y es justo **el arreglo del DELTA del 2026-11-17**: `+92 / -13` lineas
en `sp_novedades_exportar_7_tablas.sql`, con `v_bootstrap`, `v_wm_anterior`,
`v_wm_nuevo` y el filtro `fecha_actualizacion > frontera`. Los hashes de
`main` son **`e4f6b994`** (strct) y **`637fe32e`** (pgm): si una comprobacion
da uno de esos dos, el traslado salio de `main` y subio el exportador con el
DELTA falso. **Y no se notaria, porque un DELTA que baja todo no falla:
exporta de mas.** Solo **dt** sale de `main`, que es la unica rama que tiene.

**LO QUE EL HASH NO PRUEBA: el `.jenkins.yml`.** Vive en la RAIZ del repo,
fuera del arbol que se mide, de modo que los tres verdes de arriba no dicen
nada de el. Ese chequeo sigue pendiente en los tres, y es el que separa un
build que despliega de un `3D000: database "null" does not exist`.

## La politica de Gestion del Cambio de SP LATAM, y el BPP que cierra el ano

**FUENTE: "Capacitacion Proceso Gestion del Cambio - SP LATAM", Equipo IT Change
& Configuration, fechado 30/09/2026.** Lo de aqui sale de ese documento, no de
la costumbre del equipo. Aplica a Colombia, Peru, Chile y Panama, y sus
ambientes en alcance son Demo, QA/DEV, PROD y DR.

**EL PERIODO DE PROTECCION EMPRESARIAL (BPP) VA DEL 23 DE NOVIEMBRE DE 2026 AL
11 DE ENERO DE 2027, Y SOLO APLICA A PRODUCCION.** Es lo que decide si un
despliegue cabe o no:

| Tramo | Que se permite |
|---|---|
| **Fase 1: 23 nov - 10 dic** | Estandar, **Normales de impacto/riesgo BAJO o MEDIO con CAB**, y Emergencia P1. **NO se autorizan Normales de impacto o riesgo ALTO** ni los que afecten la disponibilidad. Aprobacion **solo CAB**: AID y ScoreCard quedan **inhabilitados** |
| **Fase 2: 11 dic - 11 ene** | **solo** Estandar, Seguridad (vulnerabilidad critica o dia cero) y Emergencia P1. **Ningun Normal**, y **no hay sesiones de CAB** |
| **Black Weekend 26-30 nov** y **Navidad 14-25 dic** | **congelamiento total, sin excepcion** |

**La Gestion de Excepciones NO es una autorizacion**, y el propio documento lo
dice: Change Management evalua, la Gerencia de ITSO analiza criticidad y
urgencia, y **si el riesgo o impacto es alto se escala al CIO SPLatam**.

**RESTRICCIONES DE DIAS, QUE VALEN TODO EL ANO Y NO SOLO EN BPP:**

- **No se autoriza** desplegar los **dos ultimos dias habiles del mes**.
- **No se recomienda** programar cambios **viernes ni fin de semana**.
- **No se deben programar Normales de ALTO impacto en la ULTIMA SEMANA del
  mes**; las unicas excepciones son facturacion y emergencia.

**LOS HORARIOS SON POR TIPO DE SERVICIO, Y REDSHIFT NO ESTA EN LA LISTA:**

```
Servicios de negocio ...... 23:00 - 03:00
Servicios corporativos .... 22:00 - 03:00   (SalesForce, Bizagi, SAP, Kronos)
Control-M (jobs) .......... 16:30 - 17:30
Teradata .................. 10:00-11:00  y  16:30-17:30
```

**Que Teradata tenga ventana propia y Redshift no aparezca es un hueco real, no
una omision nuestra.** Antes de fijar la hora de un despliegue hay que
preguntarle a Change Management en que categoria cae; si es "servicios de
negocio", el paso a produccion va de **23:00 a 03:00** y no por la tarde.

**EL CORTE DE RECEPCION DECIDE EN QUE CICLO ENTRA EL CAMBIO**, y es donde se
pierde una semana sin darse cuenta: *"las solicitudes fuera del horario de
corte pasan al siguiente ciclo de gestion"*.

| Tipo | Dias | Hora limite |
|---|---|---|
| Comite de Cambios | **lunes y jueves** | Colombia y Peru 10:00, Chile y Panama 08:00 |
| Analisis de Impacto (AID) | todos los dias | 10:00 |
| ScoreCard y Cambios Estandar | todos los dias | 16:00 |
| Demo medio dia / Demo 18:00 | lunes a viernes | 11:00 (con aval de Delivery) / 16:00 |

*(La pagina de "Cambios Normales" da otra hora para el CAB -- Chile 09:00,
Panama 10:00, Regional 11:00 --: **el documento trae dos tablas y no cuadran**.
La de recepcion es la que decide si llegas al ciclo.)*

**SEIS REQUISITOS QUE EL CHG DEBE TRAER O NO AVANZA:** aprobacion de **PEER,
Manager y Product Owner**; **plan de rollback** documentado (su falta se
considera riesgo inherente); **certificacion en el ambiente inmediatamente
anterior** con evidencia adjunta; la **placa de inicio** por correo -- *"si no
se envia, el cambio no sera ejecutado y se considerara cancelado"* -- y la de
cierre con evidencia de pruebas post implementacion; y **PIR obligatorio** si
el cambio falla o genera efectos no esperados.

**Y DOS PLAZOS QUE SE PLANIFICAN HACIA ATRAS:** una ventana de mantenimiento
pide **4 dias habiles** para notificar la indisponibilidad al cliente, de modo
que el cambio se presenta al comite **con una semana de antelacion**; y un
proyecto debe durar **un dia minimo en Demo**.

**LA CONSECUENCIA PARA ESTA ENTREGA, Y ES LA QUE IMPORTA:** el CHG del calculo
Reconocer esta clasificado `Risk: High` / `Impact: 1-High` como Cambio Normal.
**Desde el 23 de noviembre eso no se autoriza**, de modo que o sale antes, o
baja de clasificacion, o va por excepcion con escalamiento al CIO. Un cambio
aditivo -- crear un bucket y un rol, que no tocan disponibilidad y se revierten
borrando -- **si cabe en Fase 1** como Normal bajo o medio con CAB.

## Lo que viaja a una sesion nueva y lo que no

**LOS CUATRO `CLAUDE.md` SON EL MECANISMO: estan commiteados y el harness los
carga solo en cualquier chat nuevo sobre estos repos.** Por eso un hallazgo que
no se escribe aqui se pierde, y no es una metafora.

| Que | Viaja | Por que |
|---|---|---|
| `CLAUDE.md` de los cuatro repos | **Si, automatico** | estan en el repo |
| `docs/` commiteado | **Si**, bajo demanda | se lee cuando hace falta |
| El alcance de repos de la sesion | **Si** | es config del entorno |
| La conversacion | **No** | el transcript vive en el contenedor |
| El scratchpad | **No** | contenedor efimero, se recicla al cerrar |

**La regla que queda, y es hermana de "lo que una corrida escribe, el reset lo
borra": lo que se quiera conservar entre sesiones se commitea en el mismo turno
en que se descubre.** Un archivo en el scratchpad no es un entregable.

**LA RUTA DEL REPO EN LA MAQUINA DEL USUARIO (2026-12-13, pedida por el):**

```
C:\Users\C22373E\Repos\Experian\Calculo-Reconocer_Full_Delta
```

**ESA RUTA ES LA RAIZ QUE CONTIENE LOS CLONES, NO UN CLON**, y el de Bitbucket
de `pgm` es **`db_rcncr_btch_rdshft_pgm`** -- sin el sufijo `_full_delta`, que
es el del nombre de GitHub. De modo que el traslado va contra
`...\Calculo-Reconocer_Full_Delta\db_rcncr_btch_rdshft_pgm`.

Y el `.val` del Framework Batch se deja en
`C:\Users\C22373E\OneDrive - EXPERIAN SERVICES CORP\Reconocer - Macondo - Reconocer - Kidar\Framework Batch\DEV\`.

**EL NOMBRE DE LA RAMA DE BITBUCKET DEL 1353 SIGUE SIN ESTAR ESCRITO, Y YA NO
HACE FALTA PREGUNTARLO: el clon la trae en checkout.** `git -C <clon>
rev-parse --abbrev-ref HEAD` la resuelve, de modo que el bloque de traslado
puede tomarla de ahi en vez de pedirla. **Es hipotesis -- que el clon este en
la rama del 1353 y no en otra -- y el propio bloque la verifica**: el `rm`,
el `checkout` y el `commit` caen sobre la rama que ese comando imprima, asi
que se lee antes de seguir.


## Tres datos de ambiente que cerraron preguntas abiertas

| Dato | Como se supo | Estado |
|---|---|---|
| **QA usa el token `test`**, no `qa` | el log del job QA/DATABASE #196 imprime `ambiente TEST` y `rcncr-batch-geo-test-667397050561` | **medido.** Cierra la hipotesis que dejaba abierta la seccion de GEO para TEST |
| **DEMO no tiene fila en `geo_config`** | `03_ddl_geo.sql` siembra cuatro ambientes y DEMO no esta | **medido.** `sp_geo_exportar_insumo` resuelve el ambiente de la cuenta y levanta excepcion; **no bloquea** porque GEO corre en su propio bloque. Hay que anadir la fila antes de Demo |
| ~~La cuenta de PROD podria no ser la del `03_ddl_geo.sql`~~ **RESUELTO 2026-11-19** | **eran DOS cuentas y se cruzaban**: `324037294240` es la del **Framework Batch** en PROD (`procesosbatch`) y `696708350333` la de **Reconocer** (`reconocerbatch`). Las dos salen del MISMO archivo, `tf_fw_dynbtch_chief/production/terraform.tfvars` | **medido.** El `03_ddl_geo.sql` estaba bien. Quedan abiertos el `cluster_id` -- que ese mismo archivo declara **inferido**, y lo dice en su comentario -- y el token, que es `prod` en el bucket de GEO y `pro` en el rol cross-account |

- **EL TOKEN DEL AMBIENTE NO SE DEDUCE DEL NOMBRE DEL AMBIENTE: HAY QUE
  MEDIRLO POR CUENTA, Y LA MISMA CUENTA LLEVA CUATRO ETIQUETAS DISTINTAS
  (2026-11-24, job DEMO/TERRAFORM de `TF_RCNCR_WS5_INFRA`, rama `demo`, PR #4).**
  La cuenta `453645298399` aparece como:

  | Donde | Etiqueta |
  |---|---|
  | carpeta de Jenkins que la despliega | **DEMO** |
  | alias de la cuenta AWS (`aws_iam_account_alias`) | `eec-aws-us-eits-reconocermaster-**uat**` |
  | tag `Environment` y nombres que crea el Terraform | **`stg`** |
  | `nov_config` del paquete 1820 (`40_ddl_nov_config.sql:83-85`) | **DEMO**, rol `BURoleFor-**demo**-...` |
  | `geo_config` del paquete 1353 (`03_ddl_geo.sql:160-169`) | **UAT** |

  **Lo que MANDA es lo que el Terraform crea, y eso salio medido en la salida
  del apply**, no inferido:
  ```
  geo_bucket_name       = "stg-453645298399-rcncr-ws5-geo"
  geo_redshift_role_arn = "arn:aws:iam::453645298399:role/BURoleFor-stg-453645298399-rcncr-ws5-redshift-geo"
  ```
  Corregidos los cuatro literales de `03_ddl_geo.sql` (el `INSERT` y los dos
  `UPDATE` de reconciliacion). **La etiqueta `UAT` se queda**: es la llave con
  la que `sp_geo_exportar_insumo.sql:124-128` agrupa los once parametros de ese
  ambiente -- resuelve por `arcgis_account_id = CURRENT_AWS_ACCOUNT`, no por un
  literal `DEMO` --, y cambiarla obligaria a mover las once filas sin ganar
  nada.
  **UNA HIPOTESIS MIA CAYO AQUI EL MISMO DIA:** del error del UNLOAD
  (`BURoleFor-demo-...-redshift-unload`) deduje que el token real de la cuenta
  era `demo` y lo recomende. Es **falso**: el que la IaC usa es `stg`. Deducir
  un nombre de infraestructura del nombre de OTRO recurso es la misma clase de
  error que tomar un numero del dominio vecino.
  **~~Y QUEDA UNA PREGUNTA ABIERTA~~ CERRADA EL MISMO DIA, Y LA CONVENCION SE
  CUMPLE: el rol del UNLOAD EXISTE y se llama con `stg`.** Lo que faltaba no
  estaba en IAM a mano: estaba en **OTRO repo de IaC**, y ahi esta la trampa --
  **son DOS Terraform distintos desplegando en la MISMA cuenta**, y mirar uno
  solo hace concluir que el recurso no existe:

  | Repo de Jenkins | Job | AppID | Que crea |
  |---|---|---|---|
  | `TF_RCNCR_WS5_INFRA` | DEMO/TERRAFORM **#7273** | 29197 | el bucket y el rol de **GEO** (`10 to add`) |
  | `tf_rcncr_linea_ws5_infra` | DEMO/TERRAFORM **#7274** | 8519 | el **UNLOAD**/COPY, los buckets de triggers, staging y lotes, lambdas, Glue y Step Functions (**`135 added, 0 changed`**) |

  Medido en la salida del **#7274**, no inferido:
  ```
  "redshift_unload"     = ".../BURoleFor-stg-453645298399-rcncr-ws5-redshift-unload"
  "redshift_copy_xacct" = ".../BURoleFor-stg-453645298399-rcncr-ws5-redshift-copy-xacct"
  s3_triggers_bucket    = "stg-453645298399-rcncr-ws5-triggers-reconocer-s3"
  ```
  **Y ERAN LOS DOS LITERALES DEMO DE `nov_config`, no uno:** pedia el rol
  `BURoleFor-demo-...` **y** el bucket `demo-...-triggers-reconocer-s3`, y
  **ninguno de los dos objetos existe**. Corregidos los dos en
  `40_ddl_nov_config.sql` del paquete 1820 (strct, SLCOPRBA-1900). **Ahi basta
  cambiar el literal**: su seed es idempotente por REEMPLAZO (`DELETE` +
  `INSERT`), al contrario que `geo_config`, cuyo `INSERT` lleva
  `WHERE NOT EXISTS` y necesita los `UPDATE` de reconciliacion.
  **Barrido de la clase hecho en los seis repos:** no queda otro literal con el
  token `demo`. El unico resto son los nombres inventados de
  `03b_ddl_geo_mock.sql:136-137` (`rcncr-batch-geo-uat-...`), que **no muerden**
  porque el mock lleva `s3_enabled = '0'` y nunca toca S3: deuda cosmetica.

  **Y EL TOKEN DE PRODUCCION ES `pro`, MEDIDO EN LOS DOS APPLY DEL 2026-11-25.**
  Tercera cuenta seguida con CUATRO etiquetas, y la que manda vuelve a ser la de
  los recursos: Jenkins la llama **PROD**, el alias de AWS es
  `eec-aws-us-eits-reconocermaster-**prod**`, el tag `Environment` es **`prd`** y
  lo que la IaC crea lleva **`pro`**.

  | Apply en PROD | Resultado | Lo que dejo medido |
  |---|---|---|
  | `TF_RCNCR_WS5_INFRA` | `10 added` | `pro-696708350333-rcncr-ws5-geo` y `BURoleFor-pro-...-redshift-geo` |
  | `tf_rcncr_linea_ws5_infra` | **`135 added`** | `BURoleFor-pro-...-redshift-unload`, `...-redshift-copy-xacct` y `pro-696708350333-rcncr-ws5-triggers-reconocer-s3` |

  Corregidos los cuatro literales de PROD (`03_ddl_geo.sql` y
  `40_ddl_nov_config.sql`). **Los dos del UNLOAD se habian puesto por inferencia
  -- en DEMO los dos repos usaron el mismo token -- y el segundo apply los
  confirmo exactos**, de modo que la inferencia era buena y ahora es medicion.

  **Y EL SEGUNDO APPLY DEJA DOS COSAS QUE NO ESTABAN EN DEMO Y HAY QUE SABER:**

  1. **El bucket de triggers va cifrado con KMS (`aws:kms`), no con AES256 como
     el de GEO**, y creo su propia llave. Un `UNLOAD` contra un bucket con KMS
     necesita `kms:GenerateDataKey` en la politica del rol: si falla, el sintoma
     sera `AccessDenied` y el sitio a mirar es ese, no el nombre. La evidencia
     de que el camino funciona es el export de DEMO en estado `completado`, que
     salio sobre el mismo modulo.
  2. **El bucket de triggers quedo con notificacion cableada**
     (`aws_s3_bucket_notification.triggers`), de modo que **la cadena del
     consumidor esta ARMADA en produccion**: lo que el `UNLOAD` escriba dispara
     lambdas, Step Functions, Glue y la carga a DynamoDB. Deja de ser un
     `UNLOAD` a un bucket inerte. Conviene que el CHG lo diga.

  **Tres avisos de Wiz quedaron abiertos y el apply siguio igual**, pero son de
  PRODUCCION y conviene no heredarlos en silencio: los tres buckets llevan
  `disable_source_ip_check = true` (sin restriccion por IP de origen) y el rol
  `redshift-copy-xacct` es cross-account **sin external ID ni MFA** (regla
  IAM-057).

  **Y UNA DIVERGENCIA QUE DESTAPA EL BARRIDO Y HOY NADIE HA MEDIDO:** para la
  **misma cuenta** `667397050561`, `geo_config` usa el token `test`
  (`03_ddl_geo.sql:180-181`) y `nov_config` usa `qa`
  (`40_ddl_nov_config.sql`). Uno de los dos esta mal y no se sabe cual: lo que
  el job QA/DATABASE #196 midio es que **nuestro** resolver etiqueta QA como
  `TEST`, no el token que usa la IaC -- el nombre de bucket que ese log imprime
  era de nuestra propia siembra. **Se cierra como se cerro DEMO: con la salida
  de un apply de la cuenta de QA**, no deduciendo. Mientras no se mida, el
  UNLOAD en QA es el candidato a fallar igual que fallo en DEMO.
  **DE PASO CIERRA EL OTRO BLOQUEO:** el plan salio `10 to add, 0 to change`,
  o sea que **el bucket GEO de esa cuenta NO existia** hasta ese apply. Es la
  leccion de DEV otra vez -- un fallo con nombre propio tapando otro --: asociar
  un rol no habria bastado, porque no habia donde escribir.

**Y DE AHI SALIO LA SOLICITUD DE PRODUCCION (2026-11-19):**
`dt/docs/PETICION_DATASHARE_PROD_SERVICENOW.md`, para ServiceNow. Pide el
datashare `ds_dba_rncr_batch` con sus **nueve** relaciones, la asociacion
cross-account a la cuenta `696708350333` y los permisos del usuario de
despliegue y de `user_sp`.

**LO QUE ESA SOLICITUD DESTAPO Y NO ESTABA ESCRITO EN NINGUN SITIO: `EXECUTE`
NO BASTA PARA `user_sp`.** Ningun procedimiento del paquete se declara
`SECURITY DEFINER` -- cero coincidencias en los 116 --, de modo que corren con
los privilegios de QUIEN LOS INVOCA. Y **27 SP de la via real hacen
`TRUNCATE`**, que en Redshift exige ser DUENO del objeto y no se concede con
un `GRANT` como en PostgreSQL *(esto ultimo es hipotesis y hay que
confirmarlo)*. La salida que funciona en los dos casos es un **ROL dueno** de
los tres esquemas, concedido al usuario de despliegue y a `user_sp`: asi los
dos crean, truncan y ejecutan **sin superusuario**.

**La prueba que cierra esa solicitud no es un `SELECT` al datashare**, que es
lo que todo el mundo verifica, sino un `CREATE TABLE` + `TRUNCATE` + `DROP`
**como `user_sp`** en `bdm_tempo`. Es la unica que distingue "los permisos
estan puestos" de "los permisos sirven".

**LAS SIETE TABLAS DE NOVEDADES, MEDIDAS EN LOS TRES AMBIENTES (2026-10-30).**
Mock / DEV / QA, en filas: actividad economica 73.000 / 124.267 / 121.220;
ubicacion 88.800 / 60.493 / 74.237; contactabilidad 88.800 / 60.485 / 74.237;
ubicacion agregada 89.800 / 59.314 / 69.231; info basica 92.800 / 58.878 /
57.813; punto de interes **20.000** / 0 / 0; movilidad **1.000** / 0 / 0.
Totales 454.200 / 363.437 / 396.738. Detalle en
`dt/docs/DESGLOSE_TRES_VERTIENTES.md`.

**PUNTO DE INTERES NO ESTA EN CERO EN MOCK, Y ESO CAMBIA EL ARGUMENTO.** El
ciclo GEO mock simula la respuesta de ArcGIS y escribe `geo_distancias_mock`,
de modo que la regla SI se ejercita: 20.000 filas. En los dos ambientes reales
el cero es del **proveedor externo**, no de codigo que falte.

**Y UNA TABLA DE EVENTOS QUE SE TRUNCA POR CORRIDA NO SE MIDE POR SU
`COUNT(*)`: SE MIDE EN LA TRAZA.** `mat_info_movilidad_mock` es la unica de las
siete que es de eventos y `sp_novedades_movilidad_mock.sql:122` la trunca al
empezar, asi que su conteo es el de la ULTIMA corrida. Medida ahi da 0, y con
ese 0 se escribio en la pagina que a Movilidad le faltaba un caso que la
ejercitara. **Es falso:** `nov_control_etapa_mock`
(`sp_novedades_mock_ciclo.sql:299-310`) guarda que el **DELTA2, lote 1356604,
produjo 1.000 eventos / 1.000 personas**. Son el ARQ 97, al que el paso 3b del
e2e le cambia el texto de la direccion
(`run_reconocer_e2e_mock_full_delta.sql:264-267`): comparadas las dos fotos,
las 1.000 cambiaron `dato` y ninguna `ciudad`, `codigo_dane` ni `estrato`.

**LA VACIO LA CORRIDA MANUAL DEL LOTE 7001, Y VA TRES VECES.** Esa misma
ejecucion a mano del 2026-10-29 ya habia falseado la lectura de
`unificacion_direccion` y la de `mock_ord_control`. **El estado actual de DEV
no es el que dejo la bateria**, y antes de leer un conteo hay que preguntarse
que corrida lo escribio.

## La Fase 3 contra el segmento 27: los dos monolitos partidos, y el banco que habia dejado de probar (2026-12-02)

**HECHA Y VERIFICADA POR HUELLA EN EL BANCO; EN REDSHIFT REAL NO ESTA MEDIDA.**
La Fase 1 quito las relecturas del datashare y dejo intacto lo que de verdad se
lleva las horas: **el segmento 27 -- 60.652 s = 16,85 h de las 17,6, con 120 GB
derramados a disco y 281 GB leidos --, que resolvia el insumo de la R1 de UNA
vez.** Eso es lo que esta Fase parte.

**LO QUE ESE SEGMENTO TENIA QUE HACER EN UNA SOLA SENTENCIA, y no son los cinco
joins del insumo:**

| Pieza | Coste que esconde |
|---|---|
| `v_xpm_ubicacion_estandarizada` | **DOS funciones de ventana** por `cod_dw_ubic` (`ROW_NUMBER` y `MAX(score)`) sobre `cd0.*`, 30 columnas, y la base esta distribuida por `id_buro_persona`: **redistribuye las 1.410.450.307 filas** |
| `v_xpm_direccion_fisica` | un `SELECT DISTINCT` de **ocho** columnas sobre la base entera: otra redistribucion completa |
| `v_xpm_relacion_persona_ubicacion` | su `UNION ALL` con `rpu_generada` mas el `LEFT JOIN` contra `unificacion_direccion` |
| los cinco joins del insumo | encima de todo lo anterior |

Y **cada una ocurria DOS veces**: dentro de la sentencia de la R1 y otra vez
dentro de la de la R2.

**EL CAMBIO SON DOS PROYECCIONES POR LOTE Y UN DRIVER POR REGLA.**

| Pieza | Donde | Que |
|---|---|---|
| `bdm_tempo.stg_unif_ubic` | pasos 4b/4c de `sp_preparar_base_contacto_{edf,mock}` | `(cod_dw_ubic, texto_ubicacion, cod_dw_ciudad)`, `DISTKEY(cod_dw_ubic)`. Tres columnas de quince: las unicas que R1 y R2 piden |
| `bdm_tempo.stg_unif_dirf` | el mismo SP | `SELECT DISTINCT (cod_dw_direccion_fisica, complemento)`, `DISTKEY(cod_dw_direccion_fisica)` |
| `stg_regla{1,2}_driver` | los dos `preparar_insumo` y sus espejos | la RPU **ya filtrada** por los tres predicados del universo, `DISTKEY(id_buro_persona)`, con su `ANALYZE` antes del join |

**EL `DISTINCT` A DOS COLUMNAS NO CAMBIA EL RESULTADO, y la razon hay que
tenerla clara antes de tocarlo:** los dos insumos terminan en un `GROUP BY`
sobre **todas** sus columnas proyectadas, de modo que una fila de mas por
`(llave, complemento)` se colapsaba alli igual. Lo que se gana es que el
`LEFT JOIN` deja de multiplicar.

**POR QUE SE PUEDE FOTOGRAFIAR AL ABRIR EL LOTE, Y CUAL ES LA CONDICION QUE LO
SOSTIENE.** No es una suposicion: `v_xpm_ubicacion_estandarizada` lee **solo**
`stg_base_contacto` y `bdm_datos.geo_atributos`, sin `UNION` con nada que la
corrida escriba; `v_xpm_direccion_fisica` une la base con
`direccion_fisica_generada`, que escriben los **cuatro motores de la Regla 2**,
y los cuatro corren DESPUES de que las dos proyecciones y los dos insumos esten
construidos. **La Regla 1 no crea direcciones.**

**SI ALGUN DIA LA R1 CREA UNA DIRECCION, LA FOTO QUEDA OBSOLETA EN SILENCIO** y
hay que mover los pasos 4b y 4c a cada regla. Es la misma clase de la regresion
de los predicados de bloqueo de la Fase 1: no pierde una fila ni levanta un
error.

**Y LA R3 SIGUE LEYENDO LA VISTA A PROPOSITO:** `geo_atributos` SI cambia
durante la corrida -- el cargador GEO la llena antes de la Regla 3 -- y el
reenganche necesita las coordenadas frescas. R1 y R2 no leen coordenadas.

**COSTE CERO EN LA VIA REAL, Y NO POR SUERTE:**
`run_reconocer_e2e_real_full.sql` pasa **el mismo lote 1356301** a los tres
ciclos, de modo que el SP construye las cinco tablas una vez y las otras dos
invocaciones son un `SELECT` a `stg_base_contacto_ctl`. En la bateria mock los
lotes difieren por proceso y las dos proyecciones se construyen tres veces: son
datos mock, y mantener el diseno sin dependencias de orden entre SP vale mas
que ese ahorro.

### EL BANCO HABIA DEJADO DE TENER PRUEBA FUNCIONAL, Y NADIE LO NOTO

**`banco.sh fase dt` CORRE UN ARCHIVO.** El `deploy.par` de dt paso de 17
entradas a UNA el 2026-11-20, y `fase dt` recorre el `.par`: desde ese dia la
fase mas larga del banco compila `run_reconocer_e2e_real_full.sql` y nada mas
-- y la cadena real del banco corre sobre un stub de **cero filas**. O sea que
**"correr `fase dt` dos veces seguidas", que es lo que esta bitacora manda para
reproducir el doble DPLY, dejo de probar la bateria.**

**Resuelto con `banco/bateria.sh`**, que reconstruye las 13 entradas mock en su
orden -- el del `.par` anterior al commit `c90db8e`, que es su unica fuente --
reutilizando `transpila.py`, el mismo `psql` y el mismo `BANCO_N`. No duplica
SQL: lee los archivos del paquete.

### La verificacion, que es por HUELLA y no por titular

**`unificacion_direccion_mock` sale BYTE A BYTE IDENTICA antes y despues:
6.800 filas y el mismo `d602bd773da3e6ba32458680720177fb`.** Medido corriendo
la bateria entera dos veces sobre el banco limpio, una con el codigo viejo
(`git stash`) y otra con el nuevo. Es la salida real de la Unificacion, no un
conteo.

| Titular | Resultado |
|---|---|
| Unificacion | **50 \| 50 \| 0** |
| Ordenamiento | **45 / 44 / 1** (`F4-EMA-03`, REVISION_MANUAL) |
| Novedades | **26 / 25 / 1** (`NOV-UB-05`, SIN_DATO) |
| gate | `CERTIFICACION OK` en UNIFICACION y en NOVEDADES, cero FAILED |

**Y las otras tres tablas tambien, una vez la huella mide lo que dice medir:**
`cert_resultado` 192 filas, `cert_resultado_nov` 144 y
`unif_escenario_censo_mock` 91, **con el mismo md5 de CONTENIDO en las dos
corridas**.

**LA PRIMERA HUELLA QUE SAQUE DABA DISTINTO EN ESAS TRES, Y NO ERA UN
DEFECTO: ERA LA MEDIDA.** `MD5(ROW(x.*)::text)` incluye `fecha_hora` y
`usuario_bd`, que cambian entre dos corridas por definicion. La huella valida
enumera las columnas de CONTENIDO -- lote, modo, criterio, estado, detalle --,
y entonces las tres coinciden. **Sexta medida de observabilidad equivocada de
esta bitacora**, y la primera que casi invento un defecto en un cambio que
estaba bien: `ROW(x.*)::text` no sirve para comparar dos corridas.

### Que queda, y una contradiccion que hay que resolver antes de tocar la Fase 2

**EL GATE DE LA FASE 2 ESTA ABIERTO Y LA PROPIA FASE 0 LO PONE EN DUDA.** El
plan dice que la Fase 2 ataca los cuatro joins por expresion contra
`catalogo_divipola_cabecera`, pero la Fase 0 **midio que esos cuatro mapas son
de 884 a 2.856 filas y escribio que "difundirlos no cuesta nada"**. Las dos
cosas no pueden ser importantes a la vez. Lo cierra el bloque **M1** de
`dt/docs/incidentes/fase3_medicion_pdn.sql`: si los 29 `DS_BCAST_INNER` citan
divipola, la Fase 2 vale; si citan otra cosa, se ataca lo que el plan nombre.

**Y EL PASO 1.7 NO SE PUEDE HACER SIN MEDIR.** Las llaves de distribucion no
casan -- la base por `id_buro_persona`, las dos auxiliares por
`cod_dw_persona_ubic` --, y el arreglo exige **anadir `id_buro_persona` al
predicado** del join, que solo es neutro si un `cod_dw_persona_ubic` pertenece a
UNA persona. La M1 de la Fase 1 lo probo **dentro de las bloqueadas**
(275.841.326 = 275.841.326); en el universo que entra no esta medido. Bloque
**M3** del mismo script. Si sale > 0, anadir el predicado CAMBIARIA el
resultado y el paso no se hace.

Los otros dos bloques son **M2** (el plan de la R1 con la forma nueva, contra
los 29 broadcast y los cuatro escaneos de la Fase 0) y **M4** (el tamano de las
dos proyecciones, que dice si el `DISTKEY` de la base esta bien elegido). **Los
cuatro son de solo lectura y tres son `EXPLAIN`: no ejecutan nada.**

## La tanda B: los canales entran como filas, y la clase deja de mentir (2026-12-12)

**HECHA Y VERIFICADA POR HUELLA EN EL BANCO; EN REDSHIFT REAL NO ESTA MEDIDA.**
`mat_info_ubicacion.clase` decia `TEL` sobre direcciones judiciales y
comerciales, y no habia **ni una** fila de telefono, celular o correo. Lo cazo
una consulta del usuario: `clase = 'TEL'` con `CR 110 B NO. 136 A 64` dentro.

**EL DEFECTO ERAN TRES SALTOS Y NINGUNO ESTABA EN EL PORT DE NOVEDADES.**

| Donde | Que hacia |
|---|---|
| `02_vistas_insumo_edf_views.sql:93-95` | `contacttype '8'` (comercial) -> **5**, `'7'` (legal) -> **4**, que son codigos de `tipo_ubicacion_dir`: **4 = JUD, 5 = CCL** |
| `:472` | reexpone esa columna sin el sufijo: `cod_dw_tipo_ubicacion_dir AS cod_dw_tipo_ubicacion` |
| `sp_novedades_ubicacion_edf.sql`, etapa 3 | la leia como el catalogo de CANAL del legado, con `IN (4, 5) THEN 'Telefono'` |

**EL LEGADO TIENE DOS COLUMNAS Y DOS JOINS**, y ahi estaba la fusion: el canal
sale de `V_TIPO_UBICACION` por `UEZ.COD_DW_TIPO_UBICACION`
(`Novedad.sql:7678`) y el tipo de direccion de `V_TIPO_UBICACION_DIRECCION`
por `UTP1.COD_DW_TIPO_UBICACION_DIR` (`:7682`). **El CASE de CLASE de nuestra
etapa 9 (`:416-420`) y el de DATO (`:393-394`) son copia literal de
`Novedad.sql:8367-8371` y `:8349`, y no se tocaron.**

**CUATRO PIEZAS:**

| # | Que |
|---|---|
| B1 | toda fila de la RPU es `Geografica`. Las ramas 9 y 10 eran **inalcanzables**: ese catalogo no tiene esos codigos |
| B2 | `cod_dw_contacto_propio = FNV_HASH(id \|\| ':' \|\| index)` en las dos vistas de canal. **Se anade y no se cambia nada**, de modo que los cinco SP del Ordenamiento que ya las leen no se enteran |
| B3 | `UNION ALL` desde `v_xpm_contacto_canal` con `canal <> 'DIR'`. La geografia se **hereda** de la direccion del mismo reporte (decision del usuario): es divergencia nuestra, no paridad |
| B4 | la prioridad de cada canal sale de `rpu_orden_prioridad` por `(id, canal)`. **La rama de las direcciones NO se toca**: sigue con el `MIN` entre canales, para que ni una cambie de orden ni se pierda por no tener fila `DIR` |

**SE UNE CONTRA LA TABLA DE DIRECCIONES YA DEPURADA, NO CONTRA LA RPU, y eso
es lo que evita una regresion:** `v_xpm_relacion_persona_ubicacion` **no es
unica** por `cod_dw_persona_ubic` -- lee `stg_base_contacto` sin agrupar -- y un
`INNER JOIN` contra ella multiplicaria cada contacto por sus hermanas. Es el
mismo fan-out que ya se pago al derivar la clase de esa vista (219.000 filas
para 73.000 ids). De paso, los tres filtros del legado -- no bloqueada, no
unificada, orden de prioridad no nulo -- se aplican **sin repetirlos**: la
direccion ya los paso.

### Dos defectos que el cambio destapo, y los dos eran silenciosos

| Que | Por que no se veria |
|---|---|
| el `INNER JOIN` de los reportes iba por `e9.id`, y `v_xpm_reporte_relacion_persona_ubica` esta al grano de la **direccion** | se habria llevado **todas** las filas de canal de la etapa 2 -- la que lee `ubi_agregada` -- sin un error y sin perder una fila de la etapa 9. Hoy une por `cod_dw_persona_ubic_dir`, que para una direccion es el mismo valor |
| el `flag_op` salia **NULL** para los canales en DELTA | `stg_nov_flag_op_ubica` se construye ANTES del `UNION ALL` y solo tiene filas de la RPU. La ventana se hereda de la direccion y la etiqueta `I`/`A` sale de la llave propia contra `mat_info_ubicacion` |

### LA FUENTE DE CANALES REPITE FILAS, Y ESO NO ERA HIPOTESIS: ESTA MEDIDO

**`bdm_stage.contacto_canal` trae 25.000 filas para 24.400 llaves distintas**
-- 600 duplicados EXACTOS que siembran `seed_mock_matriz.sql` y
`seed_mock_matriz_ord.sql`. **Defecto preexistente que nadie habia visto porque
su unico lector, el Ordenamiento, agrupa.** Lo grito la tanda B: `NOV-UB-03` y
`NOV-UB-14` salieron FAILED con `filas=31900, ids=31300, duplicadas=600`, y en
DELTA2 el duplicado se **acumulaba** hasta 5.400 -- lo que de paso explicaba el
sintoma raro de que los canales *crecieran* entre fases (TEL 7.000 -> 7.600 ->
9.400).

**Mi llave era correcta; lo que estaba mal era dar por hecho que la fuente no
repite.** Resuelto con una ventana por `cod_dw_contacto_propio` en la rama B,
**en el real tambien**: alli el riesgo es el mismo por otra via -- la vista
encadena `xpm -> xpm_location -> contactinformations` sin agrupar, de modo que
un contacto colgado de dos `location` aparece dos veces con el mismo
`(id, index)`. Sin eso, `mat_info_ubicacion.id` dejaba de ser unico y el UPSERT
del cargador se volvia no determinista.

**LA LECCION, Y ES LA HERMANA DE TODAS LAS DE AQUI: una llave derivada es unica
solo si su fuente no repite, y eso se MIDE, no se supone.**

### El resultado, medido

| | Antes | Despues |
|---|---|---|
| clases en `mat_info_ubicacion_mock` | `DIR` y un `TEL` que **eran direcciones** | **las cuatro**: DIR 9.600, TEL 6.800, CEL 7.500, EMAIL 7.400 |
| dato en forma de su canal | TEL el **100% fuera** | DIR 9.600/9.600, EMAIL 7.400/7.400, CEL 7.400/7.500, TEL 6.700/6.800 |
| `id` duplicados | 0 | **0** |
| filas por fase | 31.900 / 33.300 / 36.700 | **31.300 en las tres** |
| `mat_ubicacion_agregada_mock` | una clase util | 9.700 DIR / 6.800 TEL / 7.500 CEL / 7.400 EMAIL |

**LOS 200 "FUERA DE FORMA" NO SON UN DEFECTO:** son `60444` y `31012`, de cinco
digitos, que `seed_mock_matriz_ord.sql:607,801` siembra **a proposito** para
ejercitar la gestion `NO VALIDA` del Ordenamiento.

**Y LA UNIFICACION NO SE MOVIO, PROBADO CON UNA CORRIDA DE CONTROL Y NO CON UN
RAZONAMIENTO.** `unificacion_direccion_mock` da **6.800 filas** y
`c06a8a86ece7c257671f2e85568879c3` **con la tanda B y sin ella** -- la segunda
corrida revirtio los dos SP a `a284c4b` sobre el mismo banco limpio. Titular:
`bateria OK N=100`, cero FAILED en Unificacion, Ordenamiento y Novedades.

**LA HUELLA DE LA TANDA A (`a03dee60...`) NO SE PUEDE COMPARAR CON ESTA**: son
formulas distintas. Estuve a punto de leer esa diferencia como una regresion,
que es la **septima medida de observabilidad equivocada** de esta bitacora y la
segunda en la misma fase. Una huella solo compara dos corridas si las dos se
calculan igual.

### EL GENERADOR DEL ESPEJO ESTABA DESACTUALIZADO Y REGENERAR HABRIA ROTO EL MOCK

`tools/gen_novedades_espejo_mock.py` **no tenia `stg_ubic_bloqueada`**, que la
Fase 1 metio editando el espejo a mano: el mock habria quedado leyendo la tabla
**REAL** de bloqueadas. Anadida, mas los dos nombres sin esquema que aparecen
en comentarios. **Verificado que el generador reproduce el espejo anterior BYTE
A BYTE desde el real anterior**, de modo que el diff del espejo es exactamente
este cambio y nada mas.

**La regla que queda: si un espejo se edita a mano, su generador queda mintiendo
y el dano sale la proxima vez que alguien lo corra.** El generador se actualiza
en el mismo commit que el espejo.

### Que queda

- **`NOV-UB-07` ya recorre el dominio entero** y su texto se corrigio: decia
  *"en el mock solo hay direcciones"* y el seed los tenia sembrados desde
  siempre (`seed_mock_matriz.sql:347` cruza `contact_type` 4, 9 y 10). **La
  tanda B se certifica en mock sin sembrar nada nuevo**, al contrario de lo que
  el plan asumia;
- **el contrato de `mat_info_ubicacion` cambia de grano**: de una fila por
  direccion a una por contacto. El consumidor del Batch tiene que saberlo
  **antes**, no despues;
- **tres divergencias abiertas, y hay que escribirlas como tales**: el reparto
  TEL/CEL se infiere de la forma del numero y el legado lo lee de un catalogo;
  la geografia de las filas de canal se **hereda** en vez de venir en la fila;
  y `tipo`, `zona` e `indicativo` siguen en NULL por catalogos que no llegaron;
- **la prioridad de las direcciones sigue con el `MIN` entre canales**, a
  proposito. Es medible y es trabajo futuro;
- **~~en DEV no esta medido~~ MEDIDO EN DEV EL 2026-12-13, Y SALE LIMPIO.**
  Bloque `5c` de `dt/docs/incidentes/fase4_verificacion_dev.sql`, con dato real:

  | Clase | Filas | Fuera de forma | Que es |
  |---|---|---|---|
  | **CEL** | 64.986 | **0** | |
  | EMAIL | 83.405 | 4 | 40 guiones: basura del origen |
  | DIR | 85.602 | 65 | **`dato` VACIO**, largo 0 |
  | TEL | 20.522 | 558 | largos 5, 6, 8, 9, 11 y 12, **TODOS solo digitos** |

  **LO QUE CIERRA LA PREGUNTA NO ES EL CONTEO, ES LA FORMA: ni uno de los 558
  TEL trae una LETRA**, de modo que no hay una sola direccion colada en el
  canal equivocado -- que era el defecto. Los ejemplos (`111114`,
  `114444444`) son relleno del origen, y los 65 DIR vacios son
  **preexistentes**: el `CASE` que arma `dato`
  (`sp_novedades_ubicacion_edf.sql:393-394`) es copia literal de
  `Novedad.sql:8349` y la tanda B no lo toco -- B1 cambio la CLASE, nunca el
  DATO. Los 627 juntos son el **0,25%** y son calidad de EDF, no trabajo
  abierto.
  **Y UN DETECTOR MIO QUE DIO UN FALSO POSITIVO:** para comprobar que el SP
  desplegado era el nuevo busque `THEN 'Telefono'` en `pg_proc.prosrc` como
  senal del defecto viejo, y dio **1**. Ese uno es el **correcto**
  (`:372`, `WHEN e1.canal_contacto = 'TEL' THEN 'Telefono'`); el viejo era
  `IN (4, 5) THEN 'Telefono'`. **Un detector que busca un fragmento en vez del
  predicado entero acusa al codigo bueno**, que es la hermana de la quinta
  medida equivocada. La senal valida es `cod_dw_contacto_propio`, que dio 5.

### LA AGREGADA NO ES UNICA POR LA LLAVE DE SU PROPIO UPSERT, Y LO ROMPIO LA TANDA B (2026-12-13)

**MEDIDO EN DEV, SIN JOIN Y POR TANTO SIN INFLAR NADA.** La llave del
`DELETE USING` del cargador son SIETE columnas --
`(info_basica, tipo_identificacion, numero_identificacion, ubicacion_dato,
ubicacion_codigodane, ubicacion_ciudad, ubicacion_departamento)`,
`sp_novedades_cargar_mat_ubi_agregada_edf.sql:196-204` -- y la tabla trae mas
filas que llaves en los tres canales:

| Clase | `etapa_final` filas / llaves | `mat_ubicacion_agregada` filas / llaves |
|---|---|---|
| **DIR** | 83.672 / 83.672 | **83.672 / 83.672** |
| EMAIL | 82.591 / 76.701 | **103.675 / 76.701** |
| CEL | 64.455 / 60.659 | **66.813 / 60.659** |
| TEL | 19.623 / 17.877 | **36.672 / 17.877** |

**SON DOS DEFECTOS DISTINTOS Y CONVIENE NO FUNDIRLOS:**

1. **`stg_nov_ubiagr_etapa_final` duplica por llave**, solo en canales
   (+11.432 en total). La llave de siete del cargador **ES el grano de `a7`**
   (`sp_novedades_ubi_agregada_edf.sql:245-266`), y `final1` une ese driver
   contra SIETE tablas por ese mismo grano (`:497-553`): la que traiga mas de
   una fila por grano multiplica. **El cargador no multiplica, propaga.**
2. **La MAT trae mas filas que su fuente ya filtrada** por `severidad = 1`
   (`:232`): +21.084 EMAIL, +18.795 TEL, +6.154 CEL. Con **cero huerfanas**
   -- toda fila de la MAT casa con la corrida de hoy --, la hipotesis es que
   el DELETE se materializa tambien con `severidad = 1` (`:191`), de modo que
   una fila vieja cuya llave hoy no trae severidad 1 no se borra ni se
   reinserta. **Es hipotesis**: la cierra un `TRUNCATE` de la tabla y una
   corrida limpia.

**DIR EN CERO EN LOS DOS, Y ESO ES LO QUE SENALA LA CAUSA:** una direccion no
varia sus atributos dentro del grano; un canal si, porque la tanda B le
**hereda** la geografia de la direccion del mismo reporte (B3) y el grano la
incluye. No es el `a8` de las nueve columnas: medido, `filas_a8 = granos` en
las cuatro clases y `tipo_cuenta` es **NULL siempre**.

**ES TRABAJO ABIERTO, NO UNA LECTURA**, y es la hermana del riesgo que `5d`
cerro para `mat_info_ubicacion` con cero repetidos: ahi la llave propia
(`cod_dw_contacto_propio`) lo resolvio, y en la agregada nadie lo habia
mirado. Un UPSERT sobre una llave que no distingue no es determinista.

**Y TRES MEDIDAS MIAS CAYERON EN ESTA MISMA PREGUNTA**, que es el record de la
bitacora y la leccion de metodo que queda:

| Dije | Por que era falso |
|---|---|
| *"el cero de DIR descarta que el cargador acumule"* | un `DELETE`+`INSERT` por llave deja clavado lo de llave estable y deja residuo de lo demas |
| *"el multiplicador es `a8`, que agrupa por nueve columnas"* | `filas_a8 = granos`: no multiplica |
| un `LEFT JOIN` de la MAT contra `etapa_final` para contar huerfanas | el lado derecho no es unico por esa llave, **justo lo que se estaba midiendo**: el `COUNT(*)` salio inflado 21x |

**La regla: para contar duplicados por una llave no se usa un JOIN, se usa
`COUNT(*)` contra `COUNT(DISTINCT llave)` en la MISMA tabla.** Y un
`COUNT(DISTINCT)` global no dice si un valor varia DENTRO de un grano; eso
pide `MIN(x) <> MAX(x)` por grano, que ademas esquiva la trampa del
`COUNT(DISTINCT)` de Redshift.

**LA CAUSA ESTA NOMBRADA Y MEDIDA (el mismo dia): SON `a9` Y `a11`.** En los
**10.521** granos duplicados varia exactamente `ubicacion_orden` y
`ubicacion_latitud`, y nada mas -- `a8`, `a10`, `r3`, `r6`, `r9` y el driver
en CERO. Las dos agrupan por columnas que **no estan en la llave de siete del
cargador**: `a9` por `estrato` y `zona` (`:305-307`) y `a11` por `localidad`,
`codigo_postal`, `longitud` y `latitud` (`:342-344`). Es el mecanismo que el
punto 2 de la cabecera ya avisaba para `a8`, en otras dos tablas.

**Y POR ESO SOLO LOS CANALES:** un telefono o un correo cuelga de VARIAS
direcciones de la misma persona, y B3 le hereda la geografia de cada una --
misma ciudad y mismo DANE, pero **coordenada y zona distintas**. En DIR el
`dato` ES la direccion, de modo que una direccion = una coordenada y el grano
no colapsa nada. **En el legado el caso no existe** (una ubicacion, una
coordenada): no hay conducta que reproducir, es divergencia de la tanda B.

**~~LA SALIDA RECOMENDADA ES UNA LINEA~~ HECHA Y CERRADA EN DEV CON DATO REAL
(2026-12-13, pgm SLCOPRBA-1450 `a8befb0`).** En la rama de canales del
`UNION ALL` de B3, `latitud` y `longitud` pasan a
`CASE WHEN e4.canal_contacto IS NULL THEN g.<col> END`
(`sp_novedades_ubicacion_edf.sql`, etapa 6, y su espejo REGENERADO con
`tools/gen_novedades_espejo_mock.py`). **Y el ajuste eran DOS columnas, no
tres**: `zona` ya era `CAST(NULL AS VARCHAR(30))` en `:555`, porque su
catalogo es uno de los nueve que no llegaron.

**EL RESULTADO, medido tras `TRUNCATE` + FULL del Framework, y los DOS
defectos cerraron juntos:**

| Clase | Antes `filas / llaves` | Despues |
|---|---|---|
| **DIR** | 83.672 / 83.672 | **83.672 / 83.672** -- clavado |
| EMAIL | 103.675 / 76.701 | **76.701 / 76.701** |
| CEL | 66.813 / 60.659 | **60.659 / 60.659** |
| TEL | 36.672 / 17.877 | **17.877 / 17.877** |

Y la comprobacion que NO se habia pedido y cuadra sola:
60.659 + 83.672 + 76.701 + 17.877 = **238.909**, que es exactamente el
`en_el_grano_agregada` que el bloque `5f` midio sobre la etapa 2. **La MAT ya
no trae una fila que su fuente no tenga en el grano**, y eso es mas fuerte que
los cuatro `filas = llaves` por separado: cierra la cadena entera.

Los tres canales dan **cero** `latitud`, `longitud` y `zona`; DIR conserva
**76.876 de 83.672** con coordenada (91,9%: las `M` de ArcGIS, no las `U`).
`mat_info_ubicacion` no se movio -- **254.515 filas / 254.515 ids / 0
repetidos** --, que era el riesgo de que el `UNION ALL` se filtrara.

**EL `TRUNCATE` NO ERA OPCIONAL, Y ES LA PARTE TRANSFERIBLE.** Los 10.521
granos de `a9`/`a11` NO cubrian los +21.084 de EMAIL: el resto era residuo
que el `DELETE USING` por `severidad = 1` (`:191`) dejaba clavado. Con el
ajuste solo, EMAIL habria bajado a 82.591/76.701 y se habria leido como "el
arreglo no sirvio". **Dos defectos sobre la misma tabla se separan vaciandola,
no razonando sobre la resta.**

El bloque `5g` del verificador (`dt/docs/incidentes/fase4_verificacion_dev.sql`)
deja las tres consultas y el criterio escritos, para no volver a derivarlos.


