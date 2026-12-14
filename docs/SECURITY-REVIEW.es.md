# prama-agent: revisión de seguridad

Este documento es para quien apruebe prama-agent en un servidor de trabajo. Describe qué es prama, qué
ejecuta, qué guarda, a dónde se conecta y de qué no protege. `prama-agent audit --json` entrega los datos de
cada servidor a los que se refiere este documento; adjúntalo a la revisión.

**English:** [SECURITY-REVIEW.md](SECURITY-REVIEW.md) · Endurecimiento: [HARDENING.es.md](HARDENING.es.md) ·
Reportar vulnerabilidades: [SECURITY.md](../SECURITY.md)

## Qué es

prama-agent organiza las sesiones de Claude Code de la propia persona. Son scripts de bash y un plugin de
Claude Code, con licencia Apache-2.0. No tiene un servicio propio ni un daemon que corra como root.

- **No trae un proveedor de IA propio.** Lanza el `claude` que la persona ya usa, con el plan que aprobó su
  organización, y no agrega modelos, API keys ni endpoints.
- **No tiene cuentas, telemetría ni servidor propios.** No se envía nada a los autores.
- **Tiene los mismos privilegios que la persona.** Corre con su usuario Unix, igual que los agentes que
  lanza y los hooks del plugin.

## Qué ejecuta

| Pieza | Cuándo corre | Qué hace |
| --- | --- | --- |
| `prama-agent` (bash) | Cuando la persona lo ejecuta | Lanza sesiones en un servidor tmux privado (`tmux -L prama`); lee y escribe su propio estado |
| Hooks del plugin | En cada evento de una sesión de Claude Code: inicio, mensaje, fin de turno, notificación y cierre; después de `gh pr checks` o `gh run watch`, y después de una herramienta solo si la sesión estaba esperando | Registran el estado de la sesión; al inicio, imprimen el contexto del ecosistema y un título |
| Skills del plugin | Cuando Claude decide que aplican, o la persona las invoca | Son instrucciones en Markdown y no ejecutan nada por sí solas: lo que Claude haga con ellas pasa por los permisos normales de Claude Code |
| Watchdog (opcional) | Mientras corren las sesiones propias de prama | Lee los archivos de hooks y de estado, y avisa a la persona |
| Puente con Telegram (opcional, apagado en el perfil laboral) | Solo si se activa | Envía resúmenes al chat de la persona y, si se configura, capturas de pantalla |

Cada hook del plugin es un comando fijo: `plugins/prama/hooks/prama-hook`, que ejecuta `prama-agent`. Un
hook nunca hace fallar la sesión: si falta `prama-agent` o hay un error, no pasa nada.

## Qué guarda

Todo queda en la carpeta personal de la persona, en directorios 0700 y archivos 0600:

| Dónde | Qué |
| --- | --- |
| `~/.local/state/prama-agent/` | El registro de sesiones; los archivos de salud y cuota; el registro de mensajes entre los agentes de prama (redactado y rotado a los 20 MB); los planes y la memoria de los equipos |
| `~/.local/state/prama-agent/sessions/` | Por cada sesión de Claude Code: su carpeta, aplicación y estado, un extracto de una línea del último mensaje y de la última respuesta (con los secretos redactados) y el id de su sesión de Remote Control. El primer `inbox` que corre dos días después del cierre de la sesión lo borra |
| `~/.config/prama-agent/` | La configuración. Se rechazan los archivos que otros pueden escribir |
| `~/.local/state/prama-agent/audit-sink.spool.jsonl` | Solo con `PRAMA_AUDIT_SINK`: los eventos de la bitácora aún no entregados, que salen primero la próxima vez |
| El mapa del ecosistema | Una carpeta que elige la persona, dentro de un repositorio git: archivos de aplicaciones, servidores y avisos escritos por personas y agentes. **No debe contener secretos**, y el relevamiento no los recolecta |

prama no guarda credenciales propias. La sesión de Claude Code la guarda Claude Code, y las llaves de SSH y
git quedan donde ya estaban.

## A dónde se conecta

| Conexión | Cuándo |
| --- | --- |
| A ninguna, por defecto | — |
| `github.com` | Solo con `prama-agent update` o con una instalación manual |
| `api.telegram.org` | Solo si el puente con Telegram está activo |
| SSH a los servidores de `PRAMA_HOSTS` | Solo cuando corre `prama-agent inbox`, ya sea que lo ejecute la persona o un agente mediante `/prama:inbox`, con la configuración y las llaves de SSH de la persona. Del otro lado se ejecuta un único comando de solo lectura, que `authorized_keys` puede imponer (`restrict,command=…`) |
| El remote git del mapa del ecosistema | Con `prama-agent eco sync` (por ejemplo desde una línea de cron) y cuando alguien sube cambios al mapa |
| La URL de la bitácora externa | Solo si `PRAMA_AUDIT_SINK` es una URL `https://`: un POST por cada evento registrado (agentes lanzados y detenidos, merges, avisos) |

El tráfico de Claude Code es de Claude Code: las consultas al modelo, Remote Control y los mensajes entre
las sesiones de la persona. Lo regulan la configuración de Claude Code y los managed settings de la
organización.

## Modelo de amenazas

prama es un conjunto de **barandas contra errores**. No es un límite entre la persona y sus agentes:
todos los agentes corren con el mismo usuario Unix. El aislamiento entre personas, y respecto de
producción, lo dan el sistema operativo y la política de Claude Code de la organización.

| Riesgo | Qué hace prama | Qué queda |
| --- | --- | --- |
| Un agente actúa sin confirmación | La política del servidor (`/etc/prama-agent/config.env`, de root, leída como datos) puede prohibir yolo y prevalece sobre la configuración del usuario; el perfil laboral no usa yolo | Las sesiones que no lanza prama las controlan el `defaultMode` de Claude Code y los managed settings; `audit` informa el primero |
| Un agente eleva sus permisos o agrega herramientas | Un agente no puede lanzar otros agentes con más permisos que los suyos, ni con servidores MCP, plugins, carpetas extra, otras fuentes de configuración o `--bare` | Un agente igual puede ejecutar comandos como el usuario: usa un usuario sin `sudo` ni `docker` (`audit` lo revisa) |
| Inyección de prompts a través del mapa | Al contexto de una sesión solo llegan campos cortos del encabezado y títulos de avisos, sin caracteres de control y presentados como datos del mapa; en producción, el mapa cambia por pull request; `eco import` escribe solo valores de una línea, en archivos que la persona revisa, y `eco check --against` no escribe nada | Quien pueda hacer merge en el mapa puede poner texto en el contexto de todas las sesiones: protege su rama principal |
| Inyección de prompts entre servidores | prama no les da a los agentes llaves para otros servidores; cuando un agente lee la bandeja, el texto de otros servidores se elimina | Los mensajes de Claude Code entre sesiones de distintas máquinas son de Claude Code; con `isolatePeerMachines: true`, cada uno espera aprobación |
| Secretos copiados a las ramas de los agentes | Por defecto no se copia ningún archivo a los worktrees; `audit` advierte cuando `PRAMA_WORKTREE_COPY_FILES` lista `.env`, llaves o `.mcp.json` | Un secreto que un agente escribe en su rama es del repositorio: revisa lo que hace commit |
| Secretos que se filtran a los registros, al registro de sesiones o al relevamiento | Se redactan las formas conocidas de llaves y los valores que prama cargó; el relevamiento cuenta los `.env` sin abrirlos, quita las credenciales de las líneas de cron y de los remotes, y de los bind-mounts de los contenedores lee solo el origen y el destino (nunca su entorno) | La redacción se basa en patrones: un secreto sin una forma reconocible puede pasar |
| El código cambia sin que la persona lo sepa | Los releases son tags con un tarball, `SHA256SUMS` y la procedencia de compilación de GitHub (`gh attestation verify`); `update` solo pasa a la versión que la persona indica; `audit` avisa si la instalación no es un release limpio | — |
| Trabajo que llega a producción sin revisión | El perfil laboral hace los merges por pull request; el contexto del nivel production les dice a los agentes que los cambios pasan por un PR con CI en verde y por el pipeline de despliegue, o por el camino `deploy:` de la propia aplicación seguido de su paso `verify:` cuando el mapa los da | prama no controla los permisos de despliegue del servidor: eso lo hacen la protección de ramas y el CI de la organización |

## Lista para aprobar

1. El servidor corre prama con un usuario sin `sudo`, `docker` ni grupos similares, y sin credenciales de
   producción (`audit`: user). O el servidor es solo de contexto (`setup --profile context`, o
   `PRAMA_LAUNCH=0` en la política del servidor; `audit`: launch): prama no lanza agentes, y los grupos del
   usuario son el mismo riesgo que cualquier sesión suya de Claude Code.
2. Claude Code es el plan aprobado por la organización y, si los hay, los managed settings están aplicados
   (`audit`: claude).
3. Se verificó el release: el checksum y `gh attestation verify` (paso 2 de AGENT-INSTALL), y `audit`
   muestra un tag de release sin cambios locales.
4. Donde corresponde, un archivo de política del servidor prohíbe yolo: `PRAMA_ALLOW_YOLO=0` en
   `/etc/prama-agent/config.env`, de root.
5. Telegram está apagado, salvo que se haya aprobado (`audit`: telegram). No se copian secretos a los
   worktrees (`audit`: worktree files).
6. El mapa del ecosistema es un repositorio con la rama principal protegida, y no contiene secretos.
7. En los servidores de producción, Claude Code tiene `isolatePeerMachines: true` (`audit`: peer
   machines advierte cuando el mapa llama de producción al servidor y está apagado).

## Cómo quitarlo

- `prama-agent plugin remove`;
- borra `~/.local/share/prama-agent`, `~/.local/bin/prama-agent`, `~/.local/state/prama-agent` y
  `~/.config/prama-agent`;
- si un administrador instaló una política del servidor, borra `/etc/prama-agent`.

No se modifica nada más, con una excepción: el hook de agy en `~/.gemini/config/hooks.json`, solo si se
usó agy (`prama-agent fleet hooks uninstall` lo quita).
