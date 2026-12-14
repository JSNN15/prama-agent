# prama-agent en un servidor compartido o de producción

[English](HARDENING.md) · **Español**

prama-agent se construyó en un servidor de su autor, con agentes en modo YOLO a propósito. Esa es una
decisión para una máquina que controlas. En un servidor que además corre servicios de producción, guarda
credenciales o pertenece a una organización con reglas sobre herramientas de IA, configúralo como se
describe aquí.

## Qué protege prama y qué no

Las reglas entre agentes (un agente no puede actuar sobre sí mismo ni sobre un coordinador, se queda en
su zona y su equipo, no puede hacer merge si no es el coordinador del equipo, no puede darle a otro
agente más permisos de los que tiene) son **barandas contra errores**. No son una barrera de seguridad.

- **Quien llama se identifica por proceso, y sigue siendo el mismo usuario Unix.** Cuando un comando
  corre bajo el panel de un agente, prama toma la sesión de ese panel como quien llama, diga lo que diga
  `PRAMA_SESSION`. Así, `env -u PRAMA_SESSION prama-agent fleet kill …` ya no convierte a un agente en
  el operador, y el intento queda registrado como evento `identity`. Pero todos los agentes corren con
  tu usuario y pueden leer y escribir los archivos de estado de prama, matar procesos o desprenderse de
  su panel. Un agente que intenta saltarse prama lo logra; por ejemplo, uno que leyó un archivo
  malicioso y lo obedece.
- **Los mensajes entre agentes se teclean en sus terminales.** Las tareas y los reportes le llegan a un
  agente como texto en su prompt. Un reporte es lo que escribió otro agente: uno que leyó un archivo
  hostil puede pasarle esas instrucciones al coordinador. A los coordinadores se les indica que traten
  los reportes como datos. Eso baja el riesgo, pero no lo elimina.
- **Un agente puede hacer lo que puede hacer tu usuario.** Si tu usuario está en el grupo `docker`,
  `sudo` o `lxd`, un agente tiene, en la práctica, acceso de root. Si tu usuario puede leer `~/.pgpass`
  o una carpeta de secretos, el agente también.

El aislamiento real lo da el sistema operativo: un usuario dedicado, un contenedor o una VM.

## Lista de verificación

1. **Un usuario Unix dedicado** para prama y sus agentes, fuera de los grupos `docker`, `sudo` y `lxd`,
   sin acceso a credenciales que no necesita (`~/.pgpass`, carpetas de secretos, claves de la nube).
   Mejor aún, una VM.
2. **Zonas que apunten a clones**, nunca a carpetas montadas en servicios que están corriendo. Con
   recarga en caliente, un merge local en esa carpeta es un deploy instantáneo. `zones add` y `audit`
   cruzan las zonas y sus worktrees con los bind-mounts de los contenedores en ejecución (docker, podman)
   y lo advierten.
3. **Pull requests en vez de merges locales**: con `PRAMA_MERGE_MODE=pr`, `worktree merge` sube la rama
   y abre un pull request contra la base del equipo (necesita `gh`, con sesión iniciada), y deciden tu CI
   y tu revisión. La copia de la zona nunca se escribe.
4. **Sin YOLO en este servidor**: `PRAMA_ALLOW_YOLO=0` rechaza `--yolo` en todas partes (CLI, menú, API
   de la flota, reinicios de agentes guardados como yolo) y anula `PRAMA_SKIP_PERMISSIONS=1`. Ponlo en
   `/etc/prama-agent/config.env` (de root, `chmod 644`) como una línea simple: prama la lee como dato
   después de ejecutar toda la configuración, así que una configuración de usuario que define variables no
   la deshace; un archivo del servidor que otros pueden escribir (salvo el grupo de root) o que no se puede
   leer no se ejecuta, y su política pasa a la más estricta. El `config.env` de un usuario sigue siendo
   bash: uno que redefine funciones de prama la esquiva, y por eso lo que de verdad sostiene es el
   aislamiento del sistema operativo (un usuario dedicado, un contenedor o una VM), no este ajuste.
5. **Solo los proveedores autorizados**: deja en `AGENTS=(claude)` únicamente los agentes permitidos, no
   definas `PRAMA_EXPERIMENTAL` (opencode habla con OpenRouter) y usa `PRAMA_PROFILES="default"` para
   que ningún agente pueda apuntar a otro endpoint (OpenRouter, DeepSeek, GLM). Los niveles gratuitos
   suelen guardar los prompts o usarlos para entrenar: nunca les envíes código que no puedes compartir.
6. **Telegram sin pantallas**, o sin Telegram: `PRAMA_TG_SCREENS=0` deja las pantallas de los agentes
   (que pueden mostrar credenciales o datos de clientes) en el servidor, y con `PRAMA_TG_NOTIFY=alerts`
   solo se envían alertas, no el texto de las tareas ni de los reportes.
7. **No compartas carpetas de dependencias entre worktrees** en este servidor: deja `PRAMA_WORKTREE_LINK`
   sin definir. Un `pip install` o `npm install` de un agente cambiaría el entorno de todos los demás.
   Vigila el disco: cada ejecutor de un equipo aislado tiene su propio worktree.
8. **Fija una versión**: `prama-agent update v6.8.0` deja el repo en esa etiqueta; `update` sin versión
   sigue la rama en la que estás.
9. **Solo contexto, cuando no necesitas equipos**: `prama-agent setup --profile context` (o
   `PRAMA_LAUNCH=0` en `/etc/prama-agent/config.env`) mantiene el plugin, la bandeja y el mapa, y prama no
   lanza agentes. Deja también apagadas las copias a los worktrees: `PRAMA_WORKTREE_COPY_FILES` está vacío
   por defecto; listar `.env` ahí copia secretos a la rama de cada agente.
10. **Revisa lo que prama dice del servidor**: `prama-agent audit` informa estos puntos (grupos del
   usuario, sudo, política, Telegram, versión), y [SECURITY-REVIEW.es.md](SECURITY-REVIEW.es.md) explica
   cada uno para quien apruebe la instalación. Instala desde un release verificado
   ([AGENT-INSTALL.es.md](AGENT-INSTALL.es.md), paso 2).
11. **Controla los mensajes que llegan de otras máquinas**: con el plugin prama, las sesiones de
    distintos servidores saben unas de otras, y Claude Code deja que las sesiones de una misma cuenta se
    escriban. En un servidor de producción, `"isolatePeerMachines": true` en `~/.claude/settings.json` hace
    que cada mensaje de otra máquina espere tu aprobación.
12. **Protege la rama principal del mapa del ecosistema**: todas las sesiones lo leen al empezar, así
    que quien pueda hacer merge en él puede poner texto en el contexto de todas. Cámbialo por pull
    request y no guardes secretos en él.
13. **Pide autorización primero.** Si tu organización tiene una política para herramientas de IA o para
   los proveedores con los que hablan, una herramienta que lanza muchos agentes también la necesita.

## Un `config.env` endurecido

`prama-agent setup --profile work` escribe casi todo esto por ti (ver [AGENT-INSTALL.es.md](AGENT-INSTALL.es.md)).

```bash
# Agentes y proveedores
AGENTS=(claude)
PRAMA_PROFILES="default"          # solo las cuentas propias de los agentes, sin endpoints de terceros
# PRAMA_EXPERIMENTAL queda sin definir

# Permisos
PRAMA_ALLOW_YOLO=0                # nada corre sin confirmaciones, sea cual sea el valor por defecto
PRAMA_SKIP_PERMISSIONS=0
PRAMA_FLEET_SCOPE="children"      # un coordinador administra solo a los agentes que lanzó
PRAMA_FLEET_MAX=4

# Integración a través de tu CI, nunca en una carpeta en vivo
PRAMA_MERGE_MODE="pr"
PRAMA_MERGE_TEST="make test"      # solo lo usan los merges locales
# PRAMA_WORKTREE_LINK queda sin definir

# Telegram, si se usa
PRAMA_TG_SCREENS=0
PRAMA_TG_NOTIFY="alerts"
```

Revisa el resultado con `prama-agent doctor`, y reporta cualquier cosa que pase por encima de estos
ajustes como se indica en [SECURITY.md](../SECURITY.md).
