# shellcheck shell=bash disable=SC2034
# Spanish catalog for lib/core.sh (msgid = English text; see lib/i18n.sh)
I18N+=(
  ['Unsafe path (it is a symlink): %s']='Ruta insegura (es un symlink): %s'
  ['Could not create %s']='No se pudo crear %s'
  ['The directory %s belongs to another user (uid %s); refused for safety.']='El directorio %s pertenece a otro usuario (uid %s); se rechaza por seguridad.'
  ['OpenCode (OpenRouter · open models)']='OpenCode (OpenRouter · modelos abiertos)'
  ['AGENTS']='AGENTES'
  [' agents · ↵ go · Esc close ']=' agentes · ↵ ir · Esc cerrar '
  ['%s agents · %s cockpit']='%s agentes · %s cockpit'
  ['%s agents · %s cockpit · Ctrl+b ? keys']='%s agentes · %s cockpit · Ctrl+b ? teclas'
  ['Ignored %s: it must belong to you or root and be writable only by its owner (chmod go-w).']='Se ignoró %s: debe ser tuyo o de root y solo su dueño puede escribirlo (chmod go-w).'
  ['Until %s is fixed, its policy applies at its strictest: no yolo, only the default provider.']='Hasta que se corrija %s, su política se aplica en su forma más estricta: sin yolo y solo el proveedor por defecto.'
  ['%s sets %s in a way prama cannot read as a plain line: it is not used (prama-agent audit warns).']='%s define %s de una forma que prama no puede leer como línea simple: no se usa (prama-agent audit lo advierte).'
  ['%s sets %s in a way prama cannot read as a plain line: it applies at its strictest.']='%s define %s de una forma que prama no puede leer como línea simple: se aplica en su forma más estricta.'
  ['Ignored %s: it cannot be read (chmod a+r, or ask whoever runs this host).']='Se ignoró %s: no se puede leer (chmod a+r, o pregúntale a quien administra este servidor).'
)
