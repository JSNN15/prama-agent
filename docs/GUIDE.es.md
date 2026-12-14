# Guía de prama-agent

[English](GUIDE.md) · **Español** · [README](../README.es.md)

Todo lo que hace prama-agent, una sección por tema. ¿Primera vez? Empieza por
[Primeros pasos](GETTING_STARTED.es.md). Las decisiones de diseño y sus costos: [ADRs](adr/README.md)
(en inglés).

- [La interfaz interactiva](#la-interfaz-interactiva)
- [Equipos y cockpit](#equipos-y-cockpit) · [equipos aislados](#equipos-aislados-una-rama-por-agente) · [asistentes](#asistentes-agentes-que-trabajan-para-ti) · [memoria del equipo](#memoria-del-equipo)
- [El plan en vivo](#el-plan-en-vivo)
- [Desde el celular](#desde-el-celular) · [Telegram](#telegram-control-desde-el-celular)
- [Administración de la flota](#administración-de-la-flota) · [traer de vuelta una sesión](#traer-de-vuelta-una-sesión) · [salud y cuota](#cómo-se-obtienen-la-salud-y-la-cuota)
- [Roles y enjambres](#roles-y-enjambres) · [Presets](#presets) · [Perfiles LLM](#perfiles-llm)
- [Permisos y seguridad](#permisos-y-seguridad)
- [Idiomas y temas](#idiomas-y-temas) · [Configuración](#configuración)
- [Reportar fallos](#reportar-fallos-de-prama-agent-también-los-agentes) · [Estado y hoja de ruta](#estado-y-hoja-de-ruta) · [Migrar desde v5](#migrar-desde-v5) · [Desarrollo](#desarrollo)

## La interfaz interactiva

`prama-agent` sin argumentos la abre. Una **zona** es una carpeta de trabajo con nombre, normalmente un repositorio:
`prama-agent zones add backend /srv/api` (o `setup`); `zones scan` lista los repositorios aún sin
registrar. Mientras no registres ninguna, cada repositorio git bajo `PRAMA_DISCOVER_ROOTS` (`/opt`,
`$HOME`) es una zona.

La barra inferior muestra siempre las teclas de lo seleccionado (las destructivas en rojo) y `?` abre
todos los atajos agrupados por tarea:

| Tecla | Acción | Tecla | Acción |
| --- | --- | --- | --- |
| `↑↓` `jk` `1-9` | moverse | `↵` | entrar a la sesión / elegir |
| `n` | nuevo agente (asistente) | `s` | nuevo equipo (coordinador + N agentes) |
| `m` | **equipos**: cockpit, mensaje, sumar agentes, memoria, cerrar | `+` | sumar agentes al equipo seleccionado |
| `t` | enviar una tarea (a un coordinador: un mensaje) | `c` | cockpit del equipo |
| `l` | historial (`less`) | `r` / `x` | reiniciar / cerrar (con confirmación) |
| `/` | filtrar | `f` | inspector `fzf` con vista previa |
| `,` | preferencias: idioma, tema, mouse | `?` | ayuda |
| `o` `y` `e` `p` `w` `g` | rol · permisos · remoto · perfil LLM · worktree · segundo plano | `q` | salir |

Las sesiones se agrupan por equipo: la fila del coordinador es el equipo (`▍ backend · seg (2)`, un
color por equipo) y sus agentes cuelgan debajo (`├ agy`, `└ agy-2`); `x` sobre un coordinador cierra
ese equipo y nada más. La interfaz se adapta al ancho (lado a lado desde 100 columnas, apilada en el
celular), se refresca cada 2 s y admite toques y rueda del ratón.

## El ecosistema: todas las sesiones, el mapa, y cambios que llegan a quien depende de ellos

Desde la v7, prama también trabaja sobre tus sesiones de Claude Code (las que lanza prama y las que
abres tú) y sobre tus servidores. Son cuatro piezas, un **plugin** de Claude Code, la **bandeja**, el
**mapa del ecosistema** y los **avisos de cambio**, más un **relevamiento** de solo lectura y una
**auditoría** de la instalación. Por qué está hecho así: [ADR-0007](adr/0007-claude-code-is-the-platform.md).

### El plugin

```bash
prama-agent plugin install     # desde esta instalación, para tu usuario, sin red
prama-agent plugin status
```

Sus hooks corren en cada sesión de Claude Code de tu usuario en este servidor:

- **Registran la sesión** en `~/.local/state/prama-agent/sessions/` (0700): carpeta, aplicación,
  estado, última línea (sin secretos) y enlace de Remote Control.
- **Le dan contexto al empezar**: su lugar en el mapa (aplicación, nivel, qué expone, quién la usa,
  avisos abiertos).
- **La nombran `<app>@<servidor>`**, salvo que tú le hayas puesto nombre, para que la lista de claude.ai
  y del teléfono diga dónde trabaja cada una. Tu primer mensaje completa el nombre:
  `backend@app-1 · Arreglar el login`.

Sin `prama-agent` en el PATH, los hooks no hacen nada. No agregan dependencias ni acceso a la red.

Trae cuatro skills que Claude usa cuando corresponden:

| Skill | Qué hace |
| --- | --- |
| `prama-onboard` | Prepara un servidor: auditoría, unas pocas preguntas, el mapa, el plugin y un informe de lo que falta |
| `prama-survey` | Releva el servidor y lo concilia con el mapa |
| `prama-ecosystem` | Planifica con el mapa: nivel, contratos que toca, consumidores, verificación |
| `prama-notify` | Avisa de un cambio a quien depende de él, y atiende los avisos que llegan |

También trae el comando `/prama:inbox`.

### La bandeja

```bash
prama-agent inbox              # este servidor y los de PRAMA_HOSTS
prama-agent inbox --watch      # se actualiza cada 10 s
prama-agent inbox --json       # para scripts y agentes
```

Muestra cada sesión, primero lo más urgente:

| Estado | Qué significa |
| --- | --- |
| **te necesita** | espera una respuesta (terminó con una pregunta), un permiso o un dato |
| **bloqueada** | se detuvo por un error: límite de uso, autenticación o crédito |
| **terminó** | cerró su turno y no le has respondido |
| **esperando CI** | está corriendo `gh pr checks` o `gh run watch`, en primer plano o en segundo plano |
| **segundo plano** | su turno terminó con tareas en segundo plano todavía corriendo |
| **trabajando** · **inactiva** | en un turno, o abierta sin nada pendiente |
| **desaparecida** | su proceso terminó sin cerrar |

Cada fila trae su última línea y el enlace de Remote Control, para abrirla desde el teléfono.

**Otros servidores.** `inbox --host <alias>` (o `PRAMA_HOSTS="app-1 data-2"` en `config.env`) corre
`prama-agent inbox --json --local` en ese servidor por **tu** SSH, con tus llaves y tu `~/.ssh/config`.
prama no guarda credenciales. Para limitar una llave exactamente a ese comando, en el
`~/.ssh/authorized_keys` del servidor remoto:

```
restrict,command="PATH=$HOME/.local/bin:$PATH prama-agent inbox --json --local" ssh-ed25519 AAAA… inbox-desde-laptop
```

Si quien pide la bandeja es un agente, las filas de otros servidores llegan sin su texto (última línea,
mensaje). Lo que se escribió en otro servidor no debe leerse aquí como instrucciones.

### El mapa del ecosistema

Un repositorio git, o una carpeta dentro de uno, dice qué corre dónde y quién depende de quién. Puede
vivir en un proyecto de documentación que ya exista. Hay un solo mapa para todo el ecosistema, y cada
servidor tiene un clon.

```bash
prama-agent eco init ~/repo-docs/ecosistema   # crea apps/, hosts/, notices/ y explica el formato
prama-agent eco show [app]                    # aplicaciones, nivel, servidor, quién las usa
prama-agent eco where                         # la aplicación de esta carpeta
prama-agent eco consumers backend db:main.orders
prama-agent eco check [--survey archivo.json] # coherencia, y diferencias con un relevamiento
prama-agent eco check --against inventario.yaml   # compara con un inventario que ya tienes (no escribe)
prama-agent eco import inventario.yaml [--dry-run] # empieza el mapa desde él: solo lo que le falta
prama-agent eco sync                          # git pull --ff-only (una línea de cron lo mantiene al día)
```

Cada archivo parte con líneas `clave: valor`; el formato completo está en el README del mapa.

| Archivo | Contiene |
| --- | --- |
| `apps/<id>.md` | `host`, `tier` (production, prototype o poc), `path`, `repo`, `exposes` (api:/v1/*, db:main.orders, queue:…), `consumes` (`<app>/<elemento>`), `crons`, `deploy`, `verify`, `logs`, `docs` |
| `hosts/<id>.md` | `address`, `aliases`, `tier`, `role` |
| `notices/<id>.md` | los avisos de cambio |

**Cómo se hacen los cambios en producción.** A una sesión sobre una aplicación de producción se le dice
que la cambie solo por un pull request con CI en verde y el pipeline de despliegue. Muchas aplicaciones no
tienen CI: desplegar es reiniciar un contenedor con bind-mount y verificarlo a mano. Cuando la aplicación
dice cómo se despliega (`deploy: git pull en /opt/lims, luego docker restart lims`), a sus sesiones se les
indica ese camino, y `verify:` (`curl -fsS http://localhost:8080/health`) es el paso que corren después y
cuyo resultado informan. A una aplicación de producción con `deploy` y sin `verify` se le pide preguntar
cómo se comprueba un despliegue; `eco check` lo advierte, y anota las de producción sin `deploy`.

Una carpeta pertenece a una aplicación por su ruta en su servidor. Un clon en cualquier otro lado
pertenece a ella por su remote de git, así que el trabajo hecho en un servidor sobre una aplicación
desplegada en otro igual encuentra su lugar.

Un dato va en el mapa una sola vez, y los README de cada proyecto lo enlazan en vez de repetirlo: eso es
lo que evita que la documentación de varios servidores se contradiga. **Trata el mapa como código:**
todas las sesiones lo leen, así que en producción cambia por pull request. Al contexto de una sesión
solo llegan campos cortos del encabezado y títulos de avisos, presentados como datos y sin caracteres
de control.

**Un inventario que ya tienes.** Un manifiesto de servicios o una lista de servidores se quedan donde
están: `eco check --against <archivo>` los compara con el mapa y lista lo que uno tiene y el otro no, y
dónde difieren host, ruta o nivel, sin escribir nada. Lee JSON, o YAML con PyYAML de python3 o `yq`, con
estas formas: `apps`, `services` o `applications`, y `hosts` o `servers`, cada uno como lista o como mapa
por id; o una lista de aplicaciones sin más. Los campos son `id` (o `name`, o la clave), `host` (o
`server`), `path` (o `dir`), `tier` (o `env`) y los nombres propios del mapa. `eco import <archivo>`
empieza un mapa desde él: un archivo por cada entrada que el mapa no tiene, nunca uno que existe, se
omiten los ids que no son nombres de archivo seguros y cada valor queda en una línea. Revisa los archivos
y haz commit por pull request.

### Avisos de cambio

```bash
prama-agent notice new --from backend --contract db:main.orders --title "orders.total ahora es decimal" --body -
prama-agent notice list [--app sync] [--json]
prama-agent notice show <id>
prama-agent notice ack <id> --app sync
prama-agent notice close <id>
```

1. **Se crea el aviso.** Sin `--affects`, los consumidores salen del mapa. El aviso es un archivo del
   mapa: súbelo al repositorio.
2. **Los consumidores lo ven.** Las sesiones de cada aplicación afectada lo ven en su contexto al
   empezar, hasta que esa aplicación lo confirma.
3. **Sus sesiones activas reciben el aviso.** La skill `prama-notify` además les escribe con la
   mensajería entre sesiones de Claude Code (`ListAgents` / `SendMessage`, por Remote Control).

Git es el registro y el mensaje es el recordatorio. Un mensaje de otra sesión nunca es tu aprobación:
Claude Code no lo cuenta como consentimiento, y las skills lo dicen.

### En un equipo chico

- **Cada persona entra a Claude Code con su propia cuenta** (un asiento de un plan Team o Enterprise) y
  tiene su propio usuario en cada servidor.
- **Se comparte por git:** el mapa, los avisos y el plugin. Cada sesión de cada persona parte con el
  mismo contexto, y el aviso que abre una persona aparece en la sesión de otra cuando abre la
  aplicación afectada. Una organización puede fijar el plugin desde un marketplace aprobado con los
  managed settings de Claude Code.
- **Es de cada persona:** la bandeja (tus sesiones, tu SSH), los enlaces de Remote Control y los mensajes
  entre sesiones de Claude Code, que solo viajan entre sesiones de la misma cuenta. Entre personas, el
  canal son los avisos, y los pull requests del mapa son la revisión.

### Relevamiento y auditoría

- **`prama-agent survey [--json] [--roots "/opt /srv"]`** lee el servidor sin cambiar nada:
  - repositorios, con su remote, rama, archivos sin commit, stack y documentación;
  - servicios y timers que no son del sistema, crons y contenedores, con sus bind-mounts (solo de dónde
    viene y a dónde va cada uno);
  - puertos abiertos, con pistas de bases de datos y colas;
  - sitios de nginx, Apache y Caddy, y las herramientas instaladas;
  - los privilegios del usuario que lo corre.

  Cuenta los `.env` sin abrirlos y redacta las credenciales de las líneas de cron y de los remotes.
- **`prama-agent audit [--json] [--strict]`** informa la postura de seguridad de la instalación:
  - la versión, y si es un release;
  - si prama lanza agentes aquí, o si el servidor es solo de contexto (`PRAMA_LAUNCH=0`);
  - los grupos privilegiados del usuario;
  - la política del servidor, yolo, proveedores, merges, Remote Control y Telegram;
  - los archivos que se copian a los worktrees: ninguno por defecto, y una advertencia si guardan secretos
    (`.env`, llaves);
  - las zonas, y sus worktrees, dentro del bind-mount de un contenedor en ejecución: una advertencia,
    porque un merge ahí es un despliegue (`zones add` también lo avisa, y `eco check --survey` marca una
    aplicación de producción servida así sin `deploy:`);
  - el modo por defecto de Claude Code, y si `isolatePeerMachines` está activo (una advertencia en un
    servidor que el mapa llama de producción: un `hosts/<id>.md` o una aplicación allí con `tier: production`);
  - el plugin, el estado privado y el repositorio del mapa;
  - a dónde se conecta prama.

  [SECURITY-REVIEW.es.md](SECURITY-REVIEW.es.md) explica cada revisión para quien apruebe la
  instalación. En un servidor solo de contexto, los grupos privilegiados y yolo se informan como
  información, no como advertencias: son el mismo riesgo que cualquier sesión de Claude Code de ese
  usuario, porque prama no lanza agentes allí.

## Equipos y cockpit

```bash
prama-agent swarm backend --team arquitectura --workers agy:2 --task "Separar el módulo de facturación"
prama-agent swarm backend --team seguridad --workers agy:1,claude:1 --worker-model gemini-4-carbon-medium
prama-agent swarm backend --team docs --workers agy:1 --task "Documentar la API pública"
prama-agent swarm backend --team pagos --workers auto --task "…"   # el coordinador elige agentes y modelos
prama-agent swarm backend --team pagos --workers ask --task "…"    # …o te los propone antes de lanzarlos
prama-agent teams                                 # todos los equipos: zona, nombre, coordinador, agentes, objetivo
prama-agent cockpit backend --team seguridad      # vista dividida en vivo de un equipo
prama-agent swarm stop backend --team docs        # cierra un equipo (coordinador y sus agentes)
```

**Varios equipos por zona.** Cada equipo tiene un nombre único en su zona, su propio coordinador,
objetivo y cockpit, y no se mezclan: los reportes y alertas de un agente van a su coordinador,
`bus assign executor` desde un coordinador elige a uno de sus agentes, y un coordinador no puede
gestionar, ampliar ni cerrar otro equipo. `swarm` con el nombre de un equipo existente le suma
agentes; sin `--team` crea el equipo `principal` de la zona, o pide un nombre si la zona ya tiene
equipos.

**Quién elige a los ejecutores.** Con `--workers auto` (o «🧭 El coordinador elige» en el menú) el
equipo parte solo con su coordinador: planifica, mira `prama-agent fleet agents` (las cuentas instaladas,
cuánta cuota le queda a cada una, cuándo se reinicia y si está bloqueada) y lanza el agente y modelo más
barato que sirva para cada tarea. Con `--workers ask` te propone el equipo y espera tu visto bueno. La
cuota es por cuenta y prama la recuerda aunque se cierren las sesiones, así que un coordinador no lanza
agentes en una cuenta agotada.

El coordinador recibe la lista de su equipo y el objetivo apenas está listo, delega por el bus y puede
hacer crecer su equipo (`swarm <su zona> --workers agy:2`), cambiar modelos o cerrar agentes.

El **cockpit** muestra al coordinador a la izquierda, sus agentes apilados a la derecha y el bus en vivo
abajo; se reconstruye cuando entran o salen agentes, y quien lo está mirando se queda en él. Los
agentes sin equipo tienen su propio cockpit (`prama-cockpit-<zona>-solo` cuando la zona tiene equipos).
Dentro del tmux de prama, desde cualquier agente o desde el cockpit:

| Tecla | Botón de la barra | Acción |
| --- | --- | --- |
| `Alt+m` | `◂ MENU` | volver al menú (los agentes siguen trabajando) |
| `Alt+a` | `☰ AGENTES` | lista de agentes (equipos, estado, modelo, cuota): ir a cualquiera o a un cockpit |
| `Alt+c` | `▦ COCKPIT` | cockpit del equipo ⇄ el agente con el foco |
| `Alt+o` | `▲ 2 <nombre>` / `★ <nombre>` | [lo que te necesita](#lo-que-te-necesita), el siguiente con cada pulsación; si no hay nada pendiente, tu [asistente](#asistentes-agentes-que-trabajan-para-ti) más reciente |
| `Ctrl+b n` / `Ctrl+b p` | `▶` / `◀` (celular) | agente siguiente / anterior; dentro del cockpit, el panel siguiente / anterior |
| `Ctrl+b z` | | agrandar el panel con el foco en el cockpit |
| `Alt+1` … `Alt+9` | | ir directo al agente 1…9, en el orden de la lista de agentes |
| `Ctrl+b Espacio` | clic derecho | un menú con todas las acciones de arriba, cada una con su tecla: nada que recordar y sin Alt |
| `Ctrl+b ?` | `?` | los atajos, dentro del agente |

Cada botón muestra su tecla (`◂ MENU Alt+m`, `☰ AGENTES Alt+a`, `▦ COCKPIT Alt+c`). Las teclas se
configuran con `PRAMA_MENU_KEY`, `PRAMA_NAV_KEY`, `PRAMA_COCKPIT_KEY` y `PRAMA_ASSIST_KEY`
(`PRAMA_JUMP_KEYS=0` deja `Alt+1…9` al agente); los botones funcionan con toques en Termius, Blink o
cualquier terminal con soporte de mouse. El clic derecho abre el menú de prama en vez del de tmux (cuyos
Kill y Respawn perderían la conversación del agente); una aplicación que pidió el mouse sigue recibiendo
sus clics. Dentro de tu propio tmux, prama conserva su barra y sus botones.

**¿Alt no hace nada?** En Mac la tecla Opción escribe caracteres (µ, å…) salvo que la terminal la envíe
como Meta: Terminal › Ajustes › Perfiles › Teclado › "Usar Opción como tecla Meta"; iTerm2 › Profiles ›
Keys › Left Option key › Esc+. Sin eso, `Ctrl+b Espacio` lo hace todo.

Desde la línea de comandos, `attach`, `logs` y `capture` también aceptan el número de un agente en esa
lista o una parte única de su nombre (`prama-agent attach 3`, `prama-agent logs rev`). Los comandos que
cierran o escriben (`stop`, `send`), y los agentes, siempre necesitan el nombre exacto.

### Lo que te necesita

La barra de estado muestra `▲ 2 <primero>` (`▲2` en el celular) cuando hay agentes que no pueden avanzar
sin ti:

- un diálogo esperando tu respuesta;
- un bloqueo que debe resolver una persona (login, crédito, una carpeta que aprobar, un modelo);
- un agente detenido del que nadie más se ocupa: uno sin coordinador en marcha, o un asistente.

Un límite de uso cuenta solo si ningún coordinador en marcha puede actuar (no hay, o también está detenido):
si no, se resuelve solo y al coordinador ya se le avisa.

`Alt+o`, o un toque en `▲`, te lleva ahí: primero lo más urgente, el siguiente con cada pulsación, y
después el asistente que te llamó. Dentro de un cockpit mueve el foco y conservas la vista del equipo.

Cada caso nuevo también suena en las terminales que tienes conectadas, con una campana y una notificación
OSC 9, salvo en la que ya está en ese agente. Suena como máximo una vez cada `PRAMA_TERMINAL_NOTIFY_GAP`
segundos (30), y `PRAMA_TERMINAL_NOTIFY=0` lo apaga. Que se oiga o aparezca una notificación depende de tu
terminal. El menú de prama no está conectado a tmux, así que no suena; su lista muestra el estado de cada
agente.

### Equipos aislados: una rama por agente

Varios agentes editando la misma carpeta se pisan. Por eso un equipo nuevo en una zona git queda
**aislado**: cada ejecutor trabaja en su propio git worktree (fuera del repositorio) en la rama
`prama/<equipo>/<nombre>`, creada desde la rama en que está la zona; el coordinador se queda en esa rama
e integra.

```bash
prama-agent swarm backend --team seg --workers agy:2        # aislado (por defecto; --shared para no)
prama-agent worktree status backend --team seg              # cada rama: por integrar, sin commit, atraso
prama-agent worktree merge prama-backend-seg-agy --test "pytest -q"   # integra solo si pasan los tests
prama-agent worktree sync prama-backend-seg-agy-2           # pone una rama al día con la base
```

- `merge` rechaza un checkout base con cambios y **aborta si hay conflicto**: la base nunca queda rota;
  el ejecutor hace `worktree sync`, resuelve en su worktree, hace commit y el coordinador vuelve a
  integrar. Con `--test` (o `PRAMA_MERGE_TEST`) el merge se hace y se prueba aparte, en el worktree de
  integración del repositorio (`.prama-worktrees/<repo>/.integration`, salida completa en `.integration.log`), y
  la base solo avanza, por fast-forward, a un commit que pasó. Mientras corren los tests no cambia nada en `main`
  ni en la carpeta de la zona. Los merges de un repositorio van de a uno. Los tests corren desde otra carpeta, así
  que lo que dependa del nombre de la carpeta hay que fijarlo (en `docker compose`, un `name:` al inicio del
  archivo; entonces un test que corra `up` desde ahí también actúa sobre el proyecto real). Lo que git ignora
  (dependencias, cachés) queda ahí entre merges, así que instálalas ahí una vez o en el comando de tests
  (`PRAMA_WORKTREE_LINK` no aplica: una carpeta enlazada puede apuntar al código de antes del merge). El resto se
  borra, y un proceso que los tests dejen corriendo se termina, salvo que se desprenda por su cuenta.
- Solo el coordinador (o tú) integra; un ejecutor solo hace commit en su rama y se pone al día.
- Los prompts de rol llevan el protocolo: los ejecutores hacen commit con evidencia y el coordinador
  reparte por archivos, integra una rama a la vez y pide a los demás ponerse al día.
- `swarm stop` borra los worktrees limpios e integrados y **conserva** los que tienen trabajo sin
  integrar o sin commit (`worktree clean` hace lo mismo después). Qué está integrado se decide sobre
  lo que existe: también los commits propios del worktree, aunque su rama se haya renombrado o borrado.
- Un ejecutor cerrado con `fleet kill` conserva su rama y su worktree: `worktree status` lo sigue
  mostrando (por su rama) y `worktree merge prama/<equipo>/<nombre>` lo integra.
- Un ejecutor que el coordinador suma con `fleet spawn` también recibe su propio worktree.
- Dependencias: cada worktree es un checkout nuevo. Por defecto no se copia ningún archivo: un ejecutor que
  necesite un `.env` lo recibe de ti, o lo listas en `PRAMA_WORKTREE_COPY_FILES=".env"` (se copia con
  `chmod 600` a cada worktree y al árbol donde se prueban los merges, por eso `audit` lo advierte);
  `PRAMA_WORKTREE_LINK="node_modules .venv"` comparte directorios pesados con el checkout principal en
  vez de reinstalarlos; si no, los ejecutores instalan lo que necesiten.
- En el menú, el asistente de nuevo equipo pregunta *una rama por agente* o *carpeta compartida*, y
  **Equipos → Ramas** muestra el estado de cada rama; en Telegram, equipo → **⎇ Ramas**.

### Asistentes: agentes que trabajan para ti

Los ejecutores trabajan para el coordinador. Un **asistente** trabaja para ti: el coordinador (o tú) lo
lanza con un encargo y tú le hablas directamente mientras el equipo sigue construyendo. Una guía del
código, ayuda para usar la CLI o los servicios del proyecto, textos de marketing, investigar: el
coordinador decide qué tipos necesita el trabajo.

```bash
# lo que corre un coordinador (o tú)
prama-agent fleet spawn claude backend --role assistant --name guia \
  --brief "Ayuda al operador a correr y depurar la CLI del backend. Solo lectura: los cambios van al coordinador." --plan
```

- **Se te avisa, no se te mueve la pantalla.** La barra de estado muestra `★ guia` (tócalo o pulsa
  `Alt+o`), cada terminal conectada a prama recibe un mensaje y Telegram una notificación con
  **💬 Hablar**. Las teclas que escribes en un agente nunca deben caer en otro, así que prama no te
  cambia la pantalla por su cuenta; `PRAMA_ASSIST_OPEN=switch` lo hace si llevas `PRAMA_ASSIST_IDLE`
  segundos (60) sin teclear. La lista de agentes (`Alt+a`) muestra primero a los asistentes, con ★.
- **Su encargo es su prompt de sistema** (Claude; agy lo recibe como primer mensaje) y se guarda junto a
  su estado: reinicios y cambios de modelo lo conservan. Sabe que trabaja para ti, no sale de su encargo
  ni de su carpeta, y lo que necesita al equipo (un cambio de código, un bug, una decisión) se lo envía
  al coordinador con `bus report`, que lo convierte en tareas.
- **Nadie escribe encima de ti.** Mientras escribes en un agente (conectado o desde el cockpit), los
  mensajes del bus para él esperan en su cola: `PRAMA_HUMAN_HOLD` segundos después de tu última tecla
  (20), o `PRAMA_ASSIST_HOLD` (180) para un asistente. El watchdog los entrega después.
- **Lo que escribes ahí es tuyo.** Los otros agentes no pueden leer la pantalla de un asistente con
  `logs` / `capture` (podrías pegarle una llave); `PRAMA_ASSIST_PRIVATE=0` lo permite.
- Una tarea del plan en manos de un asistente nunca se marca como estancada: te está esperando. `--plan`
  deja al asistente en solo lectura; `--worktree <rama>` le da su propia rama a uno que escribe código.
- **Tipos de agente.** El coordinador decide qué tipos de agente necesita su trabajo, guarda cada uno
  una vez y luego lo lanza por nombre; tú los ves con `prama-agent fleet type list --zone <zona> --team <equipo>`:

  ```bash
  prama-agent fleet type add guia-cli --role assistant --agent claude --model sonnet --plan \
    --brief "Ayuda al operador a usar la CLI del backend; los cambios van al coordinador."
  prama-agent fleet spawn --type guia-cli --name guia --brief "Hoy: los comandos de deploy"
  ```

  Un tipo guarda un rol (`assistant`, `executor`, `reader`), un agente, modelo y esfuerzo, si es de solo
  lectura y un encargo; vive en el estado privado del equipo y no lleva herramientas, servidores MCP ni
  skills (los presets, que escribes tú, sí).

### Memoria del equipo

Una conversación muere con su agente (un reinicio, un cambio de modelo, una cuota); las decisiones del
equipo no deberían. Cada equipo tiene una memoria compartida de notas breves y fechadas, y cada zona una
común a todos sus equipos:

```bash
prama-agent memory show backend --team seg        # las notas de la zona y luego las del equipo
prama-agent memory add backend --team seg "Las llaves JWT rotan a diario; nunca loguearlas"
prama-agent memory add backend --zone-wide "Python 3.12, FastAPI, tests con pytest -q"
prama-agent memory                                # todas: zona, equipo, notas, último cambio
```

Los agentes la usan solos: su prompt de rol les pide leerla al empezar y registrar decisiones,
convenciones y en qué va el trabajo con `prama-agent memory add` (un agente escribe en su propio
equipo). El brief del coordinador dice cuántas notas hay, así un coordinador reiniciado o un ejecutor
nuevo retoma donde iba. Las notas quedan en el servidor (`~/.local/state/prama-agent/memory`, modo
`0700`), redactadas como los reportes de fallos, con las `PRAMA_MEMORY_MAX_LINES` (200) más recientes;
solo el operador puede borrar una. El menú (**Equipos → Memoria del equipo**) y Telegram
(**🧠 Memoria**) también las muestran y agregan.

## El plan en vivo

No deberías tener que preguntarle al coordinador qué está haciendo. Él mantiene el plan del equipo con
comandos de una línea, prama lo muestra en vivo y el watchdog lo contrasta con lo que los agentes
hacen de verdad.

```bash
prama-agent plan add "Rotar las llaves JWT" --deps T1 --est 90m --scope "src/auth/keys.py" --accept "Las llaves rotan a diario y los tokens antiguos siguen valiendo" --check "pytest tests/auth"
prama-agent bus assign prama-backend-seg-agy "Rota las llaves sin downtime" --task T2   # T2 → en curso
prama-agent bus report "14 passed @3f9c2a1" --task T2                                    # (ejecutor) T2 → revisión
prama-agent plan done T2 --evidence "pytest tests/auth: 14 passed"
prama-agent plan verify T2 --done            # prama corre el --check de T2 en la rama del agente: pasa → lista ✓
prama-agent plan replan "La auditoría pide rate limiting primero"                        # r2, queda en el historial
prama-agent plan backend --team seg            # tablero  ·  plan timeline  ·  plan log  ·  plan html
```

- **Tablero y línea de tiempo en vivo**: en el cockpit del equipo (un panel propio), en el menú
  (**Equipos → 📋 Plan**, `v` cambia de vista), en Telegram (equipo → **📋 Plan**) y como archivo HTML
  autocontenido.
- **Hecho para planes que cambian**: cada replanificación es una revisión numerada con su motivo,
  marcada en la línea de tiempo (↻) y en las tareas que tocó (Δ); el historial nunca se reescribe.
- **Verificado, no declarado.** `--accept` dice con palabras qué debe lograr la tarea y nunca se ejecuta;
  `--check` es el comando que lo prueba. Hay tres formas de verificar una tarea, porque no todo trabajo tiene
  un comando:
  - **Un comando.** `plan verify T2` (o `plan done T2 --verify`) corre `--check` donde está el trabajo, el worktree
    del responsable en un equipo aislado, y registra el código de salida y el commit: si pasa se muestra **✓
    verificada por prama**; si falla se muestra **✖**, reabre una tarea marcada lista y llega a Telegram. En una
    terminal, el operador confirma el comando antes de que corra.
  - **La puerta del merge.** `worktree merge --test` deja su resultado en las tareas abiertas de esa rama, solo.
  - **Una lectura.** Para documentos, análisis o decisiones, `plan accept T2 "<qué se leyó>"` registra quién lo
    leyó y sobre qué commit (**☑ la leyó alguien**). El responsable de una tarea no puede aceptar su propio
    trabajo; la palabra del operador queda como suya.

  Cualquiera de estas deja de valer cuando cambia el trabajo o la tarea: reabrirla o cambiar el título, los
  archivos, `--accept` o `--check` la borra, y un commit posterior en la rama del responsable (o, sin rama propia,
  en los archivos declarados de la tarea) la muestra como **↻ cambió después**. La evidencia escrita a mano
  (`--evidence`) queda como lo que es, una afirmación; el texto de un `bus report` es historial, no evidencia; una
  tarea *lista* sin evidencia alguna queda **sin verificar**.
- **Marcas derivadas de lo que los agentes hacen de verdad**: una tarea *en curso* sin actividad en la
  terminal de su responsable durante `PRAMA_PLAN_STALE_MIN` (20) minutos queda **estancada**; una cuyo
  responsable ya no existe queda **sin dueño**; dos tareas en curso cuyos alcances de archivos declarados
  se solapan quedan **solapadas**, y una cuyas dependencias terminaron y nadie tomó queda **lista para
  empezar**. El watchdog avisa al coordinador y a Telegram, una vez por hora, tarea y tipo.
- Solo el coordinador (o tú) cambia el plan; un ejecutor mueve su propia tarea (avance, reporte).

Cómo avanza una tarea:

```mermaid
%%{init: {"theme":"base","themeVariables":{"fontFamily":"ui-sans-serif, system-ui","primaryColor":"#e0f2fe","primaryBorderColor":"#0284c7","primaryTextColor":"#0f172a","lineColor":"#64748b","edgeLabelBackground":"#ffffff"}}}%%
stateDiagram-v2
  direction LR
  [*] --> todo: plan add
  todo --> doing: bus assign --task · plan start
  doing --> review: bus report --task
  review --> doing: se piden cambios
  review --> done: plan done --evidence
  doing --> blocked: plan block
  blocked --> doing: desbloqueada
  todo --> dropped: plan drop
  doing --> dropped: plan drop
  done --> [*]
  note right of doing
    el watchdog la marca estancada
    si su responsable no muestra actividad
  end note
  note right of done
    sin evidencia queda como
    no verificada hasta tenerla
  end note
```


Una tarea, del plan a `main`:

```mermaid
%%{init: {"theme":"base","themeVariables":{"fontFamily":"ui-sans-serif, system-ui","actorBkg":"#a855f7","actorTextColor":"#ffffff","actorBorder":"#7e22ce","signalColor":"#475569","signalTextColor":"#0f172a","noteBkgColor":"#fef3c7","noteBorderColor":"#f59e0b","activationBkgColor":"#e0f2fe"}}}%%
sequenceDiagram
  autonumber
  actor Tú
  participant C as ❖ Coordinador
  participant P as 📋 Plan
  participant E as ✦ Ejecutor (su rama)
  participant G as ⎇ git main
  participant W as 🛡 Watchdog
  Tú->>C: swarm backend --team seg --task "Endurecer auth"
  C->>P: plan add T1…T5 (dependencias, archivos, estimación, verificación)
  C->>E: bus assign … --task T2
  Note over P: T2 → en curso (responsable agy)
  E->>E: código + tests, commits en prama/seg/agy
  E->>C: bus report "14 passed" --task T2
  Note over P: T2 → revisión
  C->>G: worktree merge agy --test "pytest -q"
  alt los tests pasan
    G-->>C: integrado en main
    C->>P: plan verify T2 --done (corre su --check: ✓)
  else fallan los tests o hay conflicto
    G-->>C: merge deshecho, main intacta
    C->>E: corrígelo · worktree sync
  end
  W-->>C: T4 lleva 20 min sin actividad
  W-->>Tú: 📱 alerta con [Ver] [Hablar] [Reiniciar]
```

## Desde el celular

El cockpit rinde mejor en tablet o computador, y está pensado para funcionar también en el celular:

- **Modo compacto, automático.** En una pantalla de menos de `PRAMA_COMPACT_COLS` (100 columnas) el
  cockpit muestra un agente a la vez, a pantalla completa, y la barra inferior pasa a botones grandes
  para tocar: `◂` menú · `◀` anterior · `☰` agentes · `▶` siguiente · `▦` cockpit. Gira a horizontal o
  abre la misma sesión en un computador y vuelve la vista dividida. Si agrandaste un panel tú mismo
  con `Ctrl+b z`, se respeta. (tmux ≥ 3.3; con 3.2, agranda a mano con `Ctrl+b z`.)
- **El menú se adapta** al ancho: una columna, etiquetas cortas y la vista en vivo del agente
  seleccionado debajo de la lista.
- **Usa mosh.** Mantiene la conexión al pasar de wifi a datos, en túneles y con la pantalla bloqueada,
  donde SSH se corta. En el servidor: `sudo apt install mosh` y abre UDP 60000-61000; en el celular,
  Termius o Blink: `mosh usuario@servidor -- prama-agent`. `prama-agent doctor` te dice si mosh está
  disponible.
- **Remote Control para conversar.** Un agente lanzado con `--remote` aparece en la app de Claude: lo lees y le
  respondes ahí, sin terminal.
- **Telegram, opcional, para un vistazo.** Ver el estado de un equipo, la cuota, hablar con el coordinador o cerrar
  un equipo toma dos toques desde el bot (ver abajo). Sin él, prama no tiene cómo avisarte cuando no hay una
  terminal conectada y ningún agente puede decírtelo.

## Administración de la flota

La API detallada que usan los equipos, disponible para ti y para el coordinador; `--json` da salida
para máquinas.

```bash
prama-agent fleet status --json              # estado, motivo de bloqueo, modelo, preset, cola, cuota
prama-agent fleet spawn agy backend --preset cheap --task "Agrega tests a utils/date.ts"
prama-agent fleet model prama-claude-backend-2 sonnet      # mismo panel, misma conversación
prama-agent fleet edit  prama-claude-backend-2 --effort high --preset reviewer
prama-agent fleet restart <sesión> · fleet kill <sesión> · fleet restore [<sesión>] · fleet agents · fleet presets · fleet models agy
prama-agent fleet hooks status               # hooks de salud de cada CLI
```

- **Watchdog.** Una sesión interna arranca con el primer agente y se detiene cuando la flota queda
  vacía. Avisa al coordinador del equipo del agente y a Telegram, si está configurado, cuando un agente
  se bloquea, se detiene, se recupera o cruza el umbral de cuota, y entrega las tareas en cola cuando el
  agente vuelve a estar listo. Los problemas de un coordinador, o de un agente sin equipo en una zona
  con varios equipos, te llegan solo a ti (Telegram): ningún otro equipo se entera.
- **Límites para los agentes** (contra errores; ver *Permisos y seguridad*). Un agente no puede actuar sobre sí mismo ni sobre un coordinador, solo
  dentro de su alcance (`PRAMA_FLEET_SCOPE=zone|children|all`), y `spawn` respeta `PRAMA_FLEET_MAX`.
  Las mismas reglas valen cuando un agente usa los comandos de primer nivel (`stop`, `restart`, `send`,
  un lanzamiento directo `prama-agent <agente> <zona>`, que nunca puede crear un coordinador);
  `stop --all` es solo tuyo. Cada acción queda registrada en el bus.
- **Los diálogos son tuyos.** Una sesión que muestra un permiso o una pregunta queda en `WAITING`: no se
  escribe nada en ella, porque en Claude Code Enter sobre un diálogo de permiso significa *Sí*. Sus mensajes
  esperan en la cola, un agente nunca puede responderlo, `prama-agent send` se niega salvo que agregues
  `--force`. Aparece de inmediato en [lo que te necesita](#lo-que-te-necesita), y si sigue abierto
  `PRAMA_WAIT_ALERT` segundos (120) también recibes un mensaje.
- **Los reinicios conservan la configuración.** `prama-agent restart`, `fleet restart` y el botón de
  reinicio de Telegram relanzan el agente en el mismo panel desde su configuración guardada (incluido lo
  que cambiaste con `fleet edit`) y retoman su conversación; una conversación de Claude que nunca
  recibió un mensaje empieza de nuevo con el mismo id.
- **Cambiar de modelo nunca altera tus valores por defecto.** prama reinicia el agente con `--model` en
  vez de escribir `/model`, que en Claude Code también reescribe tu modelo global. Los ids de modelo de
  agy se validan contra `agy models`, porque agy usa en silencio su modelo por defecto si el id no
  existe.

### Traer de vuelta una sesión

Una sesión puede terminar sin que nadie la cierre desde prama: una caída, un `tmux kill-session`, un
reinicio. prama guarda una copia de la configuración de cada sesión (modelo, permisos, equipo, worktree,
encargo, id de conversación), así que nada se pierde con ella:

```bash
prama-agent restore                 # qué puede volver y cómo terminó cada una
prama-agent restore prama-claude-backend     # esa: misma configuración, carpeta y conversación
prama-agent restore --all           # todo lo que terminó solo, primero los coordinadores
```

- **Se te avisa.** Cuando una sesión termina y nadie la cerró desde prama, el watchdog avisa una vez a su
  coordinador, a tus terminales y a Telegram, con el comando a correr. Cerrarla con `fleet kill`, `stop`,
  `swarm stop` o su propio menú no genera alerta, y aun así puede volver si cambias de idea. Un servidor
  recién reiniciado todavía no tiene watchdog que te avise: el menú muestra primero `↺ Restaurar` (un
  Enter lo trae todo de vuelta) y `prama-agent status` muestra lo que terminó.
- **Vuelve como estaba.** Sus tareas en cola siguen ahí, un miembro vuelve a su equipo (restaura primero
  al coordinador; `--all` lo hace) y un agente lanzado desde un equipo recibe de nuevo su prompt de rol.
- **Se niega antes que adivinar:** si otro proceso sigue usando la conversación (dos escritores la
  corromperían), si la sesión correría en otra carpeta (su CLI no encontraría la conversación) y con los
  daemons, cuya tarea no se guarda. Un agente de Claude que nunca recibió un mensaje empieza de nuevo.
- Un agente solo puede traer de vuelta a un agente que él lanzó, nunca a un coordinador. Quedan guardadas
  las `PRAMA_CLOSED_KEEP` (30) sesiones más recientes, en el directorio privado de estado.

### Cómo se obtienen la salud y la cuota

| | Claude Code | Antigravity (`agy`) |
| --- | --- | --- |
| Hooks | `SessionStart`, `UserPromptSubmit`, `Stop`, `StopFailure`, `Notification`, … inyectados por sesión con `--settings` | `SessionStart`, `PreInvocation`, `Stop` (el texto del error se clasifica) |
| Dónde | solo en la sesión; `~/.claude` no se modifica | una entrada con nombre, `prama-agent`, en `~/.gemini/config/hooks.json` (agy no admite hooks por sesión); no hace nada fuera de los paneles de prama; `fleet hooks uninstall` la elimina |
| Cuota | `rate_limits` de la statusline (5 h / 7 d) | buckets de `quota` de la statusline para la familia del modelo activo |
| Reanudar | `--session-id` / `--resume <id>` | `--conversation <id>` (id que informan los hooks) |

Los hooks deciden si un agente está **bloqueado** y por qué. Si está inactivo o trabajando se sigue
leyendo de su pantalla, que además detecta los diálogos que aparecen antes de los hooks (login,
confianza en la carpeta, selector de modelo). Si ya usas una statusline propia en Claude Code, prama la
encadena.

### Qué les dice el watchdog a los agentes, y cuándo

Cada mensaje escrito en un coordinador le cuesta un turno sobre todo su contexto, así que el watchdog dice
poco, y una vez:

- **Un bloqueo o una detención se avisa después de `PRAMA_ALERT_GRACE` segundos (90).** Los errores del
  servidor y los límites momentáneos que se resuelven solos en ese tiempo nunca se avisan, ni tampoco su
  recuperación: "se recuperó" llega solo a quien supo del problema. Un agente cerrado a propósito ya no
  está para entonces. Uno que recae una y otra vez (bloqueado, unos segundos trabajando, bloqueado de
  nuevo) cuenta desde la primera vez, y el mismo problema no se vuelve a avisar en `PRAMA_ALERT_REPEAT`
  segundos (30 min).
- **Un agente ocupado recibe sus notas juntas.** Mientras trabaja (o está bloqueado), las notas del
  watchdog esperan en un resumen, cada una una vez (las `PRAMA_DIGEST_MAX` más nuevas, 12), y llegan como
  un solo mensaje cuando vuelve a su prompt.
- **Notas del plan:** todas las de una pasada en un mensaje, como mucho una por tarea y tipo cada hora, y
  la misma nota de nuevo solo si la tarea cambió o después de `PRAMA_PLAN_REPEAT` segundos (6 h). Quedan en el bus como eventos `plan`.
- **Cuota:** un aviso por cuenta y ventana (la ventana se identifica por su hora de reinicio, guardada en
  disco), así que ni una baja bajo `PRAMA_QUOTA_WARN` ni un reinicio del watchdog lo repiten.
- El "run /login to restore Remote Control" de Claude Code no es un bloqueo: el agente sigue trabajando.

El watchdog además publica el estado de cada agente en cada pasada (`PRAMA_STATE_VIEW_TTL`, 15 s), así la
lista de agentes, `status`, `bus status` y `fleet status` muestran la flota sin leer cada pantalla. Nada
que escriba en un agente confía en esa copia: la entrega siempre lee la pantalla.

## Roles y enjambres

| Rol | Uso |
| --- | --- |
| `✦ executor` | implementa y prueba; informa con `prama-agent bus report` |
| `❖ coordinator` | planifica, delega con `bus assign` y administra la flota |
| `◉ reader` | revisor de solo lectura: plan mode, del que no puede salir; responde con `bus report` |
| `♺ daemon` | procesa una cola de tareas en bucle (`--loop 60 --task "…"`) |
| `★ assistant` | trabaja para ti: le hablas tú y reporta a su coordinador (`--brief "…"`, ver [asistentes](#asistentes-agentes-que-trabajan-para-ti)) |

```bash
prama-agent bus assign prama-agy-backend-2 "Implementa /health y corre pytest"
prama-agent bus assign executor "…"              # por rol: el ejecutor más reciente
prama-agent bus report "Endpoint listo; 18/18 tests ok"
prama-agent bus watch                            # eventos en vivo
```

`assign` acepta un nombre exacto de sesión o un rol y nunca hace coincidencias parciales; un rol solo
alcanza al propio equipo de quien envía (o, para un agente sin equipo, a su zona). Solo se escribe en
agentes listos o trabajando, nunca en una shell; lo demás queda en cola (colas Maildir, seguras con
varios consumidores) con su remitente (`[TAREA DE <sesión>]`) y el watchdog lo entrega cuando el
agente está listo. Los caracteres de control nunca se teclean. Un límite de uso con renovación conocida
retiene al agente y su cola hasta esa hora: entonces se le dice que siga, antes de lo que estaba en cola. Sin hora
conocida se reintenta tras `PRAMA_BLOCK_TTL` (15 min). `prama-agent send` escribe el texto tal cual, sin esas
reglas, y se niega si el agente se detuvo y su panel es una shell (el texto se ejecutaría como comando; `--force`
para el operador). `assign` te dice que escribió la tarea;
agrega `--wait [segundos]` si el siguiente paso depende de eso: vuelve cuando el hook del propio CLI vio
enviado el prompt, y da código de salida 3 si solo quedó escrita o en cola (nunca la envía de nuevo: un
tiempo agotado no prueba que el mensaje se perdió).

agy no tiene una opción de prompt de sistema: una conversación nueva de agy recibe su prompt de rol
(bus, equipo, rama, plan) como primer mensaje; una retomada ya lo tiene.

## Presets

`--preset <nombre>` aplica de una vez agente, modelo, esfuerzo, rol, prompt adicional y una carpeta de
skills. Incluidos: `reviewer` (Claude, solo lectura), `architect` (Claude, esfuerzo muy alto) y `cheap`
(agy Flash para trabajo mecánico). Los tuyos van en `~/.config/prama-agent/presets/<nombre>.env`; un
`SKILLS_DIR` con carpetas `<skill>/SKILL.md` se monta como plugin solo para ese agente. Ver
[presets/README.md](../presets/README.md).

## Permisos y seguridad

| Modo | Flag | Comportamiento |
| --- | --- | --- |
| **ASK** (por defecto) | `--ask` | el agente pregunta antes de cada acción |
| **PLAN** | `--plan`, `--role reader` | modo de solo lectura nativo del CLI |
| **YOLO** | `--yolo`, `PRAMA_SKIP_PERMISSIONS=1` | sin confirmaciones; para servidores aislados que controlas |

Garantías de diseño (detalle en [docs/ARCHITECTURE.md](ARCHITECTURE.md)):

- **Servidor tmux dedicado**: tus sesiones tmux y tu `~/.tmux.conf` nunca se tocan.
- El estado de ejecución vive en `~/.local/state/prama-agent` (modo `0700`); nada en `/tmp`.
- Estado, colas y eventos son datos: nunca se ejecutan con `source` ni `eval`. (Los archivos de
  configuración sí se cargan, a propósito; `plan verify` corre el `--check` del coordinador después de
  mostrarlo.)
- Las claves de API nunca aparecen en la línea de comandos (`ps`); se aplican dentro del panel.
- Objetivos tmux exactos: cerrar `prama-claude` nunca cierra `prama-claude-backend`.
- Cerrar una sesión envía TERM, y luego KILL, al grupo de procesos de cada panel: un agente que ignora
  `SIGHUP` no sobrevive. Cuando la terminal de un panel desaparece por otra vía (su sesión cerrada desde
  tmux, o el servidor tmux caído), su supervisor termina al agente de la misma forma: ningún agente sigue
  corriendo donde nadie lo ve ni lo puede detener.
- Un lector no puede pedir salir del plan mode (Claude: sin `ExitPlanMode`), y la aprobación del plan
  cuenta como diálogo: no se escribe nada encima y ningún agente puede responderla.
- **Un agente nunca da más de lo que tiene.** No puede lanzar ni editar a otro agente con más permisos
  que los suyos, ni pasarle al CLI que lanza un flag de permisos o algo que corre o alcanza cosas sin
  preguntar (`--mcp-config`, `--plugin-dir`, `--plugin-url`, `--add-dir`, `--agents`, `--agent`,
  `--setting-sources`, `--bare`), ni lanzar o hacer `fleet edit` de un agente con un preset que preaprueba
  herramientas o trae esas cosas: eso lo da el operador.
- **Los archivos de configuración se ejecutan solo si son seguros:** tuyos o de root y que otros no
  puedan escribir (su grupo, solo si es tu propio grupo; cualquier otro se ignora, con un aviso).
- **Manda lo que dice el servidor:** lo que diga `/etc/prama-agent/config.env` sobre `PRAMA_ALLOW_YOLO=0` y
  `PRAMA_PROFILES` se lee de ese archivo como líneas `CLAVE=valor`, después de ejecutar toda la
  configuración, así que el archivo de un usuario que define variables no lo afloja. Si el archivo del
  servidor se ignora (otros pueden escribirlo, o no se puede leer), o define una de esas claves de una
  forma que no es una línea simple, esa política se aplica en su forma más estricta: sin yolo y solo el
  proveedor por defecto. Como todo aquí, es una baranda y no una barrera: el `config.env` de un usuario es
  bash y podría redefinir las funciones de prama, y un agente que corre como tú puede cambiar tus archivos
  y la configuración de su propio CLI.
- **El registro del bus no guarda secretos:** claves y tokens se reemplazan por `***`, y conserva los
  `PRAMA_EVENTS_MAX_KB` más nuevos (20 MB) más un archivo anterior.
- **Un merge espera el correo del ejecutor:** `worktree merge` se niega mientras el ejecutor tenga mensajes
  que aún no recibe (una corrección llegaría después de su trabajo); `--unread-ok` integra igual.
- **Política del servidor:** `PRAMA_LAUNCH=0` deja el servidor solo de contexto (prama no lanza agentes,
  digan lo que digan los usuarios), `PRAMA_ALLOW_YOLO=0` rechaza yolo en todas partes, `PRAMA_PROFILES` lista
  los perfiles de proveedor permitidos, `PRAMA_TG_SCREENS=0` deja las pantallas de los agentes fuera de
  Telegram y `PRAMA_MERGE_MODE=pr` convierte los merges en pull requests. `prama-agent doctor` muestra
  la política vigente.
- **Los roles son barandas, no un sandbox.** Quién puede hacer merge, cambiar el plan o administrar la
  flota se decide por quien llama: la sesión del panel bajo el que corre el comando (o, para un proceso
  desprendido de él, el panel en que tmux lo arrancó) o, si no hay, `PRAMA_SESSION`. Aun así, todos los agentes corren con tu usuario y podrían editar los archivos de
  prama. Las reglas evitan errores; para contener a un agente hostil, corre los agentes con otro
  usuario, en un contenedor o en una VM. Ver [prama en un servidor compartido o de
  producción](HARDENING.es.md).

Para reportar vulnerabilidades, ver [SECURITY.md](../SECURITY.md).

### En el trabajo: el perfil de trabajo

`prama-agent setup --profile work [--zone <nombre>=<ruta>]…` configura una máquina de trabajo en un paso,
sin preguntas: solo Claude, sin yolo, sin Remote Control, integraciones como pull requests, zonas solo
donde las nombres, sin copiar `.env` a los worktrees, sin Telegram, como mucho 4 agentes. Es un bloque en
tu `config.env`, que se reemplaza al aplicarlo de nuevo. Una sesión de Claude Code puede hacer toda la
instalación por ti siguiendo [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md); después arrancas `prama-agent`
desde tu propia terminal.

### Solo contexto: el plugin, la bandeja y el mapa, sin agentes

Muchas personas trabajan con su propio usuario, con `docker` o `sudo`, y solo quieren lo que lee sus
sesiones de Claude Code: el plugin, la bandeja, el mapa y los avisos, sin equipos. `prama-agent setup
--profile context` escribe eso como un bloque de `config.env` (reemplaza al perfil de trabajo, y al revés):
`PRAMA_LAUNCH=0`, sin yolo, sin descubrir zonas, sin copias a los worktrees, sin watchdog, sin Telegram.
Desde entonces prama se niega a lanzar un agente o un equipo, desde la línea de comandos, el menú u otro
agente, y `audit` muestra el servidor como solo de contexto. Un administrador puede fijarlo para todos los
usuarios con `PRAMA_LAUNCH=0` en `/etc/prama-agent/config.env`.

### Una bitácora externa

En entornos regulados, cada intervención debe quedar en una bitácora externa a la que solo se puede
agregar. `PRAMA_AUDIT_SINK` la enciende (por defecto está apagada):

```bash
PRAMA_AUDIT_SINK="file:/var/log/prama/audit.jsonl"   # se agrega al final, una línea por evento (flock)
PRAMA_AUDIT_SINK="https://logs.example/prama"        # un POST por evento (application/json)
```

Cada evento es una línea JSON: `ts`, `event`, `host`, `user` y `prama`, más los campos propios del evento:
- `agent_started` y `agent_stopped`: `session`, `by` y `detail`;
- `merge`: `mode` (local o pr), `repo`, `branch`, `base`, `commit`, `worker`, `by`, y `tested` o `pr`;
- `notice_created`, `notice_acknowledged` y `notice_closed`: `notice`, y `from`, `title`, `affects`,
  `contract` o `app`, y `map`.

Los valores se redactan igual que en el registro del bus. Un evento que no se puede entregar espera en
`~/.local/state/prama-agent/audit-sink.spool.jsonl` (0600) y sale primero la próxima vez, así la
bitácora conserva su orden. `audit` advierte mientras haya eventos esperando. La URL puede llevar un
token: nunca llega a una línea de comandos, y `audit` muestra solo su host. Un administrador puede fijar
el destino para todos los usuarios en `/etc/prama-agent/config.env`, donde prevalece sobre los archivos
de los usuarios.

## Telegram (control desde el celular)

Opcional. Hasta que lo configures no se carga ni se muestra nada de él, y `prama-agent telegram off`
(`PRAMA_TELEGRAM=0`) lo apaga si ya está configurado: detiene el bot y deja su configuración para `telegram on`.

```bash
prama-agent telegram setup     # pega el token de @BotFather y envía al bot el código de un solo uso
prama-agent telegram start     # bot 24/7 en una sesión persistente (status | logs | restart | stop)
```

Emparejamiento con código de un solo uso (solo tu chat y tu usuario quedan autorizados), menús con
botones y argumentos validados contra listas blancas. Desde el bot puedes:

- **Equipos** (`/equipos`): todos los equipos, varios por zona, con sus agentes, estado, modelo y
  cuota; *hablar al coordinador* (lo que escribas después le llega a él), ver su pantalla, sumar un
  agente o cerrar ese equipo (con confirmación). *Nuevo equipo* pide la zona, el equipo (uno existente,
  un nombre sugerido o el tuyo) y los ejecutores (`agy × 1-3`, …), y toma tu siguiente mensaje como
  objetivo.
- **Alertas** (`/alertas`): los agentes que te necesitan (bloqueados por login, crédito o cuota,
  detenidos, o sobre el 90 % de una ventana de cuota), cada uno con *ver pantalla*, *reiniciar* y
  *cerrar*. Las alertas del watchdog también llegan como mensajes con botones *ver pantalla*, *hablar* y
  *reiniciar*: actúas con un toque; las alertas del plan y las verificaciones fallidas llegan con los
  botones del equipo.
- **Daemons** (`/daemons`): los agentes daemon con su estado y su cola; *encolar tarea* toma tu
  siguiente mensaje.
- **Memoria del equipo** (equipo → 🧠 Memoria): las últimas notas del equipo; *agregar nota* toma tu
  siguiente mensaje.
- **Avisos** (`/avisos`): elige qué te manda el bot — todo, lo importante (sin tráfico del bus), solo
  alertas o nada — y `/silencio 1h` (30m, 8h, 24h, off) para recibirlos sin sonido. También desde el
  servidor: `prama-agent telegram alerts important`, `prama-agent telegram mute 8h`.
- **Cuota** (`/cuota`): 5 h / 7 d / contexto por agente, marcada al 90 %.
- **Agentes**: ver pantalla, hablar, lanzar, reiniciar o cerrar; **reportes de fallos** de los
  agentes (`/reportes`).

Los comandos funcionan en ambos idiomas (`/equipos` = `/teams`, `/alertas` = `/alerts`,
`/silencio` = `/mute`…); el menú y los textos del bot siguen el idioma de la interfaz.

El bot equivale a una terminal remota: protege tu cuenta de Telegram con verificación en dos pasos.

## Reportar fallos de prama-agent (también los agentes)

Los agentes usan prama todo el día, así que son los primeros en notar cuando algo falla. Todos los
roles traen un canal interno para eso:

```bash
prama-agent feedback "fleet model agy-backend-2 gemini-4-neon-medium: reinició con el modelo anterior"   # agente o tú
prama-agent feedback list                  # reportes abiertos (también en doctor, el menú y Telegram /reportes)
prama-agent feedback show <id>             # reporte y contexto: versión, agente, modelo, estado, últimos eventos
prama-agent feedback export <id> | gh issue create -R JSNN15/prama-agent -t "…" -F -
prama-agent feedback close <id>
```

Los reportes quedan en el servidor (`~/.local/state/prama-agent/feedback`, modo `0700`), con las claves
de proveedores y todo lo que parezca un token reemplazado por `***`. Un reporte repetido se cuenta en
vez de duplicarse, el operador recibe aviso (bus y Telegram) y **nada se publica sin ti**: `export`
genera el Markdown para la [plantilla de reporte](../.github/ISSUE_TEMPLATE/bug_report.yml), tú lo revisas
y lo publicas.

## Perfiles LLM

`--profile` dirige Claude Code a otro endpoint compatible con Anthropic: `openrouter`, `deepseek`,
`glm` o `local` (un router como claude-code-router). Las claves van en `providers.env` (`chmod 600`).

```bash
prama-agent profiles
prama-agent claude backend --profile deepseek
```

## Idiomas y temas

Toda la herramienta habla los dos idiomas: el menú, la
CLI, los prompts de rol de los agentes (así reportan en tu idioma) y el bot de Telegram. Sigue tu
locale (`es_*` → español), o elige con `prama-agent lang es|en|auto`. `prama-agent theme` muestra los
temas (midnight, ocean, forest, ember, violet, light para terminales claras, mono de alto contraste);
pintan el menú, la barra de tmux de cada agente y el inspector fzf. Ambos están también en el menú, en
**⚙ Preferencias** (`,`), donde al recorrer los temas se previsualizan en vivo.

## Configuración

`/etc/prama-agent/config.env` y luego `~/.config/prama-agent/config.env` (sintaxis bash, ver
[config/config.env.example](../config/config.env.example)).

| Variable | Por defecto | |
| --- | --- | --- |
| `ZONES` / `ZONE_DIRS` | descubiertas | directorios de trabajo con nombre |
| `PRAMA_SKIP_PERMISSIONS` | `0` | `1` = YOLO por defecto |
| `PRAMA_DEFAULT_REMOTE` | `0` | control remoto de los CLIs activado por defecto |
| `PRAMA_FLEET_MAX` / `PRAMA_FLEET_SCOPE` | `8` / `zone` | límites de la flota para los agentes |
| `PRAMA_HOOKS` / `PRAMA_STATUSLINE` | `1` / `1` | hooks de salud / telemetría de cuota |
| `PRAMA_QUOTA_WARN` | `90` | umbral de alerta de cuota (%) |
| `PRAMA_WATCH_INTERVAL` | `5` | segundos entre pasadas del watchdog |
| `PRAMA_WATCH_FULL` | `60` | cada cuántas pasadas el watchdog mira a todos los agentes, hayan cambiado o no |
| `PRAMA_WATCHDOG` | `1` | watchdog de la flota. Se reinicia solo si falla y vuelve cuando un agente termina un turno, salvo que lo hayas detenido (`fleet watchdog stop`, hasta el próximo lanzamiento) |
| `PRAMA_SWARM_WORKERS` | `agy:2` | ejecutores por defecto de `swarm` (`auto`: elige el coordinador; `ask`: primero te propone) |
| `PRAMA_SEND_DELAY` | `0.3` | pausa entre pegar un mensaje en un agente y presionar Enter (s) |
| `PRAMA_ACCOUNT_BLOCK_TTL` | `3600` | cuánto tiempo `fleet agents` muestra bloqueada una cuenta tras un 429 (s) |
| `PRAMA_MENU_KEY` / `PRAMA_NAV_KEY` / `PRAMA_COCKPIT_KEY` / `PRAMA_ASSIST_KEY` | `M-m` / `M-a` / `M-c` / `M-o` | teclas de navegación en tmux |
| `PRAMA_WAIT_ALERT` | `120` | segundos que un diálogo sigue abierto antes de enviarte un mensaje |
| `PRAMA_TERMINAL_NOTIFY` / `PRAMA_TERMINAL_NOTIFY_GAP` | `1` / `30` | hacer sonar tus terminales cuando algo empieza a necesitarte / como máximo una vez cada tantos segundos |
| `PRAMA_HUMAN_HOLD` / `PRAMA_ASSIST_HOLD` | `20` / `180` | segundos que esperan los mensajes del bus después de que escribes en un agente / un asistente |
| `PRAMA_ASSIST_OPEN` / `PRAMA_ASSIST_IDLE` | `notify` / `60` | `switch`: lleva a un operador inactivo (segundos sin teclear) al asistente nuevo |
| `PRAMA_ASSIST_PRIVATE` | `1` | `0` deja que otros agentes lean la pantalla de un asistente |
| `PRAMA_COMPACT_COLS` | `100` | clientes más angostos reciben el modo celular |
| `PRAMA_FEEDBACK_MAX_OPEN` | `50` | reportes abiertos antes de pedir a los agentes que esperen |
| `PRAMA_SWARM_ISOLATE` | `1` | equipos nuevos en una zona git: un worktree y una rama por ejecutor |
| `PRAMA_WORKTREE_LINK` | — | directorios enlazados desde el checkout principal en cada worktree (`node_modules .venv`) |
| `PRAMA_MERGE_TEST` | — | comando de tests que cada `worktree merge` debe pasar antes de integrar |
| `PRAMA_MERGE_TEST_TIMEOUT` | `1800` | segundos para esos tests; pasado eso, el merge no se integra |
| `PRAMA_LANG` | `auto` | idioma: `es`, `en`, `auto` (según el locale); `prama-agent lang` |
| `PRAMA_THEME` | `midnight` | tema de color; `prama-agent theme` los lista |
| `PRAMA_TUI_MOUSE` | `1` | mouse y toques en el menú |
| `PRAMA_TELEGRAM` | `auto` | `0` apaga Telegram, aunque esté configurado (`prama-agent telegram on\|off`) |
| `PRAMA_TG_NOTIFY` | `all` | avisos de Telegram: `all`, `important`, `alerts`, `off` (`/avisos` del bot lo reemplaza) |
| `PRAMA_CLOSED_KEEP` | `30` | sesiones terminadas que se guardan para `prama-agent restore` |
| `PRAMA_MEMORY_MAX_LINES` | `200` | notas que guarda cada memoria de equipo / zona |
| `PRAMA_PLAN_STALE_MIN` | `20` | minutos sin actividad antes de marcar estancada una tarea en curso |
| `PRAMA_VERIFY_TIMEOUT` | `1800` | segundos que `plan verify` deja correr una verificación |
| `PRAMA_EXPERIMENTAL` | `0` | habilita agentes experimentales (OpenCode) |

Los **worktrees** (`-w <rama>`) se crean fuera del repositorio
(`<padre>/.prama-worktrees/<repo>/<rama>`), reutilizan la rama si ya existe sin reiniciarla y copian
`.env`, `.env.local` y `.mcp.json`.

## Estado y hoja de ruta

| Agente | Estado |
| --- | --- |
| Claude Code | soportado: hooks, cuota, reanudación, presets, control remoto |
| Antigravity (`agy`) | soportado: hooks, cuota, reanudación, validación de modelos, control remoto |
| OpenCode | **experimental**: integrado y probado, desactivado por defecto (`PRAMA_EXPERIMENTAL=1`) |
| Hermes Agent | **en evaluación**, no integrado |

Lanzar agentes en otros servidores por SSH desde el mismo prama-agent está planificado.

OpenCode y Hermes son los dos candidatos serios para usar modelos abiertos (Qwen, Kimi, GLM,
DeepSeek) vía OpenRouter como agentes de bajo costo. La evaluación y los criterios para habilitarlos
están en [docs/ROADMAP.md](ROADMAP.md).

## Migrar desde v5

`prama-agent doctor` detecta y limpia lo que dejó v5: borra el bus inseguro `/tmp/prama-bus`,
`doctor --restore-tmux-conf` restaura tu `~/.tmux.conf` original y avisa de agentes que corren fuera de
prama (no sobreviven a un corte de SSH). Las sesiones de v5 vivían en tu tmux personal; v6 usa su
propio servidor.

## Desarrollo

```bash
make lint          # bash -n, shellcheck, py_compile
make test          # tests del bot de Telegram + suite de extremo a extremo en tmux, HOME y estado aislados
make test-matrix   # la matriz del CI en contenedores locales: Ubuntu 22.04, Debian 12, Ubuntu 24.04
make screenshots   # docs/img/*.png desde una flota de demostración (requiere chromium)
make demo         # docs/img/demo-*.gif, la demo del README (chromium + python3-pil)
```

El CI corre la suite en contenedores limpios (tmux 3.2a, 3.3a y 3.4; un usuario sin privilegios con
`/bin/sh` como shell), más shellcheck, actionlint, CodeQL y OpenSSF Scorecard. Las Actions están
fijadas por SHA de commit y Dependabot las mantiene al día; los releases se publican desde el tag y
`CHANGELOG.md`.

Arquitectura, invariantes de seguridad y API interna: [docs/ARCHITECTURE.md](ARCHITECTURE.md)
(en inglés). Contribuir: [CONTRIBUTING.md](../CONTRIBUTING.md). Cambios: [CHANGELOG.md](../CHANGELOG.md).
