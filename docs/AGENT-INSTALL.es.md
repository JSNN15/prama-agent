# Instalar prama-agent con un agente

Estas son instrucciones para que un agente de programación (Claude Code) instale prama-agent para la
persona con la que trabaja. El agente verifica lo que instala, lo conecta con sus sesiones de Claude Code
y con su mapa del ecosistema, y entrega un informe que alguien pueda aprobar. Dale este archivo al
agente, o pega:

> Lee https://github.com/JSNN15/prama-agent/blob/main/docs/AGENT-INSTALL.es.md e instálame prama-agent.
> Este servidor es `<nombre>`, nivel `<production|prototype|poc>`. El ecosistema está documentado en `<repo o carpeta>`.

**English:** [AGENT-INSTALL.md](AGENT-INSTALL.md)

## Para el agente: qué hacer

Corre cada paso, muéstrale su salida a la persona y detente en el primer error para decir qué falló.
**Pregunta antes de usar sudo.** Nunca ejecutes en una shell un script descargado de la red. Nunca abras
archivos `.env` ni otros secretos.

### 1. Revisa los requisitos

`bash --version` (≥ 4.4), `tmux -V` (≥ 3.2), `git`, `jq`, `flock`, `python3` y `claude --version`. Se
recomienda `gh`, para verificar el release. En Debian o Ubuntu, lo que falte es
`sudo apt install tmux git jq util-linux python3`. Pregunta primero.

### 2. Descarga un release y verifícalo

```bash
tag=$(git ls-remote --tags --refs --sort=-v:refname https://github.com/JSNN15/prama-agent.git 'v*' | sed 's|.*/||' | grep -v -- - | head -n1)
work=$(mktemp -d) && cd "$work"
gh release download "$tag" -R JSNN15/prama-agent -p "prama-agent-$tag.tar.gz" -p SHA256SUMS
sha256sum -c SHA256SUMS                                               # el checksum que publicó el release
gh attestation verify "prama-agent-$tag.tar.gz" -R JSNN15/prama-agent  # lo construyó el workflow de release de este repositorio
```

Ambos comandos requieren `gh` con sesión iniciada (`gh auth status`). Sin `gh`, o sin sesión, descarga los dos archivos desde `https://github.com/JSNN15/prama-agent/releases/download/$tag/`
con `curl -fsSLO` y corre `sha256sum -c SHA256SUMS`. Avísale a la persona que se saltó la verificación de
procedencia.

### 3. Instálalo solo para este usuario

Si `~/.local/share/prama-agent` ya existe, se trata de una actualización: en vez de clonar, usa ahí
`prama-agent update "$tag"` y después corre el `diff` de abajo contra esa carpeta.

Sin sudo: va a `~/.local/bin` y `~/.config/prama-agent`. La instalación es un clon de git, para que
después funcione `prama-agent update`. El tarball verificado demuestra que el clon es el mismo código:

```bash
git clone -q --branch "$tag" --depth 1 https://github.com/JSNN15/prama-agent.git ~/.local/share/prama-agent
tar -xzf "prama-agent-$tag.tar.gz"
diff -r --exclude=.git "prama-agent-$tag" ~/.local/share/prama-agent && echo "el clon coincide con el release verificado"
bash ~/.local/share/prama-agent/install.sh
```

### 4. Aplica el perfil que necesita este servidor

- **En un servidor de trabajo o compartido:**

  ```bash
  ~/.local/bin/prama-agent setup --profile work [--remote] --zone backend=/ruta/al/backend
  ```

  Escribe un bloque en `~/.config/prama-agent/config.env`: solo Claude, sin yolo (`PRAMA_ALLOW_YOLO=0`),
  merges por pull request, sin descubrir zonas, sin copiar `.env` a los worktrees, sin Telegram y como
  máximo 4 agentes. `--remote` mantiene Remote Control activo en las sesiones que lanza prama; agrégalo
  si la persona maneja sus sesiones desde claude.ai o el teléfono. Cada zona es un nombre corto para la
  carpeta de un proyecto. Apunta a clones, nunca a carpetas desde las que se sirve un servicio en
  funcionamiento.
- **Cuando la persona solo quiere el plugin, la bandeja y el mapa, sin equipos** (por ejemplo con su
  propio usuario, con `docker` o `sudo`):

  ```bash
  ~/.local/bin/prama-agent setup --profile context [--remote]
  ```

  Desde entonces prama no lanza agentes en este servidor (`PRAMA_LAUNCH=0`), y `audit` lo informa como
  solo de contexto.
- **En el servidor propio de la persona:** `prama-agent setup` pregunta en vez de eso.

### 5. Conéctalo con Claude Code

```bash
~/.local/bin/prama-agent plugin install    # desde el clon verificado: sin red
```

Desde ahora, cada sesión de Claude Code que abra la persona informa su estado a `prama-agent inbox` y parte
con su lugar en el mapa del ecosistema. También recibe las skills `prama-onboard`, `prama-survey`,
`prama-ecosystem` y `prama-notify`. El plugin solo ejecuta `prama-agent`. Para quitarlo:
`prama-agent plugin remove`.

### 6. Integra el servidor al mapa del ecosistema

Sigue la skill **prama-onboard**. Si no puedes cargarla en esta sesión, lee
`~/.local/share/prama-agent/plugins/prama/skills/prama-onboard/SKILL.md`.

1. Encuentra el mapa. Si ya existe en un repositorio, clónalo y corre
   `prama-agent eco init <clon>/<carpeta>`, que solo lo registra. Si todavía no existe, créalo dentro
   del proyecto de documentación que indicó la persona.
2. Releva el servidor con la skill **prama-survey**. Agrega este servidor y sus aplicaciones al mapa, y
   corre `prama-agent eco check`.
3. Sube los cambios del mapa en una rama y abre un pull request. No hagas push a su rama principal.

### 7. Informa

```bash
~/.local/bin/prama-agent audit
~/.local/bin/prama-agent doctor
```

Entrégale a la persona un informe breve:

- **Qué se instaló:** el release, y si pasaron la verificación del checksum y la de procedencia.
- **El perfil** que se aplicó.
- **El mapa:** su ruta y el pull request.
- **La auditoría:** cada advertencia, con su significado según [SECURITY-REVIEW.es.md](SECURITY-REVIEW.es.md).
- **Lo que no se pudo hacer, y por qué.**

En un servidor de producción, sugiere `"isolatePeerMachines": true` en `~/.claude/settings.json`: así, un
mensaje de una sesión de otra máquina espera su aprobación.

No lances agentes desde tu propia sesión. Claude Code no arranca dentro de otra sesión de Claude Code, y
la flota debe ser de la persona. Dile:

> Listo. `prama-agent inbox` muestra cada sesión y lo que necesita. `prama-agent` abre el menú.

## Para la persona: antes de usarlo en el trabajo

- **Primero, la aprobación de tu empresa:** el proveedor de IA (Claude Code con el plan de tu empresa) y
  el envío de código de la empresa a ese proveedor. prama no agrega un proveedor propio: lanza el `claude`
  que ya usas. [SECURITY-REVIEW.es.md](SECURITY-REVIEW.es.md) está escrito para quien lo apruebe.
- **Usa tu propia máquina o VM, o un usuario dedicado.** En un servidor compartido, córrelo con un usuario
  sin `sudo`, fuera del grupo `docker` y sin credenciales de producción: un agente puede hacer todo lo que
  ese usuario puede. `prama-agent audit` dice cuáles de estas condiciones aplican. Ver
  [HARDENING.es.md](HARDENING.es.md).
- **Las actualizaciones las decides tú:** `prama-agent update vX.Y.Z` pasa a un release que ya revisaste.
  Después de actualizar, corre `prama-agent plugin update`.
- **Para deshacerlo:**
  - `prama-agent plugin remove`;
  - borra el bloque entre `# >>> prama work profile` y `# <<< prama work profile` en
    `~/.config/prama-agent/config.env`;
  - `rm -rf ~/.local/share/prama-agent ~/.local/bin/prama-agent ~/.local/state/prama-agent`.
