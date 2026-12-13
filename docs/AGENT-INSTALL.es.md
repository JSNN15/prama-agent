# Instalar prama-agent con un agente (perfil de trabajo)

Estas son instrucciones para que un agente de programación (Claude Code) instale y configure
prama-agent en una máquina de trabajo para la persona con la que trabaja, que luego lo usa desde su
propia terminal. Dale este archivo al agente, o pega:

> Lee https://github.com/JSNN15/prama-agent/blob/main/docs/AGENT-INSTALL.es.md e instálame prama-agent
> con el perfil de trabajo. Mis zonas son `<nombre>=<ruta>` …

**English:** [AGENT-INSTALL.md](AGENT-INSTALL.md)

## Para el agente: qué hacer

Corre cada paso, muestra su salida a la persona y detente en el primer error para decir qué falló.

1. **Revisa los requisitos.** `bash --version` (≥ 4.4), `tmux -V` (≥ 3.2), `git`, `jq`, `flock`,
   `python3`. En Debian/Ubuntu lo que falte es `sudo apt install tmux git jq util-linux python3`:
   **pregunta a la persona antes de correr cualquier cosa con sudo.** `claude --version` debe funcionar
   (Claude Code es el único agente del perfil de trabajo).
2. **Instala una versión fija, solo para este usuario** (sin sudo: `~/.local/bin`, `~/.config/prama-agent`):

   ```bash
   tag=$(git ls-remote --tags --refs --sort=-v:refname https://github.com/JSNN15/prama-agent.git 'v*' | sed 's|.*/||' | grep -v -- - | head -n1)
   git clone --branch "$tag" --depth 1 https://github.com/JSNN15/prama-agent.git ~/.local/share/prama-agent
   bash ~/.local/share/prama-agent/install.sh
   ```

   Dile a la persona qué versión instalaste. No ejecutes un script bajado de la red con una tubería a la shell.
3. **Aplica el perfil de trabajo con las zonas de la persona** (cada zona es un nombre corto para la
   carpeta de un proyecto; apúntalas a clones, nunca a carpetas desde las que se sirve un servicio):

   ```bash
   ~/.local/bin/prama-agent setup --profile work --zone backend=/ruta/al/backend --zone web=/ruta/al/web
   ```

   Escribe un bloque en `~/.config/prama-agent/config.env`: solo Claude, sin yolo (`PRAMA_ALLOW_YOLO=0`),
   sin Remote Control, integraciones como pull requests (`PRAMA_MERGE_MODE=pr`), sin descubrir zonas, sin
   copiar `.env` a los worktrees, sin Telegram, como mucho 4 agentes. Luego muestra la revisión de la
   instalación.
4. **Revísalo:** `~/.local/bin/prama-agent doctor`. Informa lo que marque.
5. **Entrega.** No lances agentes desde tu propia sesión: Claude Code se niega a arrancar dentro de otra
   sesión de Claude Code, y la flota debe ser de la persona. Dile:

   > Listo. Cierra esta sesión y corre `prama-agent` en tu terminal. Dentro de un agente, `Ctrl+b Espacio`
   > abre un menú con todas las acciones y `Ctrl+b ?` muestra los atajos.

## Para la persona: antes de usarlo en el trabajo

- **Primero la aprobación de tu empresa:** el proveedor de IA (Claude Code en el plan de tu empresa) y
  enviarle código de la empresa. prama no agrega proveedores propios; arranca el `claude` que ya usas.
- **Usa tu propia máquina o una VM, o un usuario dedicado.** En un servidor compartido, córrelo con un
  usuario sin `sudo`, sin el grupo `docker` y sin credenciales de producción: un agente puede hacer todo lo
  que ese usuario puede. Ver [HARDENING.es.md](HARDENING.es.md).
- **Las actualizaciones las decides tú:** `prama-agent update vX.Y.Z` pasa a una versión que revisaste.
- Para deshacer el perfil, borra el bloque entre `# >>> prama work profile` y `# <<< prama work profile`
  en `~/.config/prama-agent/config.env`.
