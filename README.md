# Blade Bots

Mod de DataCenter Tycoon (DCT ModKit) que hace que los bots de servicio instalen **blades repuestos que ya están guardados en su propio bot hub o en las estanterías** dentro de las **bahías vacías de los mainframes** asignados a ese hub, y que usen blades de las estanterías cuando hace falta un repuesto para una **reparación pendiente**.

No fabrica, encarga ni crea blades: usa el mismo trabajo de cambio de blade (`EDCTRepairJob::BladeSwap`) que el juego ya usa cuando un blade falla, y deja que el bot del hub haga el viaje y la instalación.

## Requisitos

- DataCenter Tycoon con **DCT ModKit 0.8.8** (probado con 0.8.8).
- Partida en single-player o como **host** de co-op. En co-op solo actúa el host; co-op con invitados aún no está probado (`coop: testing`).
- La carpeta del mod debe estar en `DCTMods/BladeBots/` dentro de la instalación del juego.

## Instalación

Se puede instalar desde [ModRack Launcher](https://github.com/ModworksDCT/DCT-Launcher) (**Get mods > Blade Bots**) o descargar el ZIP de la release y extraerlo en `DataCenter Tycoon/DCTMods/`.

Instalación manual:

Copiar esta carpeta completa dentro de `DataCenter Tycoon/DCTMods/`:

```
DCTMods/
  BladeBots/
    mod.json
    main.lua
    bladebots_ui.lua
    config.json
    README.md
```

El ModKit carga los mods Lua al iniciar el juego. No hace falta añadirlo a `load_order.txt`; si se quiere forzar un orden, se puede añadir `BladeBots` a ese archivo.

## Qué hace

Cada `interval` segundos (solo el host):

1. Recorre cada `DCTBotHub` de la partida y mira únicamente los actores de su lista `Targets`.
2. Se queda solo con los que son mainframes con almacenamiento de bahías (`BladeRepair.Stock.Bays`).
3. Si algún mainframe de ese hub tiene un **cambio de blade por fallo pendiente** (job activo o bahía marcada como fallida), ese hub espera: los reemplazos por fallo tienen prioridad.
4. Busca la primera bahía vacía de un mainframe del hub.
5. Lee el inventario actual del hub (`hub.Magazine`), las estanterías (`DCTSupplyShelf` / `BP_DCT_SupplyShelf_C`, sus `Compartments[].Stacks[]`) y el registro de blades (`DCTBladeRegistryComponent`) en ese momento; no da por hecho cantidades ni blueprints fijos.
6. Elige un blade repuesto según la política de abajo (los blades del `Magazine` tienen preferencia en empates; si el mejor está en una estantería, lo mueve al `Magazine` del hub antes de pedir el trabajo).
7. Pide al juego su propio trabajo de `BladeSwap` en esa bahía, haciendo que el `SwapReference` del mainframe apunte al repuesto elegido. El bot del hub despega, coge el blade del `Magazine` del hub y lo instala.
8. Espera a que termine el trabajo y libera el hub para el siguiente. Hay como máximo **un trabajo nuevo por hub a la vez**.

Además, si hay un **trabajo de reparación pendiente** en un mainframe del hub y el `Magazine` no tiene un blade compatible con su `SwapReference` (tamaño, rol, blueprint y piezas), el mod busca en las estanterías uno compatible y lo mueve al `Magazine` del hub para que el bot del juego pueda completar la reparación. No toca otros mainframes del mundo que no estén en `Targets`, no usa blades de otro hub y no fabrica nada.

## Política de selección (B + fallback A)

- **Mainframe con blades (B):** se agrupan los blades instalados por `(Blueprint, Role)` y gana el grupo mayoritario. El tamaño mayoritario del grupo se usa como preferencia de orden, pero **todas las bahías aceptan S y L** (comprobado en partida instalando un `BladeS` en un mainframe de tipo L).
- **Mainframe completamente vacío (A):** se usa el rol y tamaño configurados (`default_role`, `default_size`; por defecto `compute` y `S`).
- **Orden de preferencia del repuesto en el hub:**
  1. mismo blueprint + mismo rol + mismo tamaño
  2. mismo blueprint + mismo rol
  3. mismo rol + mismo tamaño
  4. mismo rol
  5. rol y tamaño por defecto (fallback A)
  6. rol por defecto
  7. tamaño por defecto
  8. cualquier blade compatible del hub
- Los empates entre grupos mayoritarios prefieren el rol/tamaño por defecto y luego el nombre de blueprint en orden alfabético.
- Se ignoran entradas que no sean `BladeS`/`BladeL`, sin `Instance` válida, con `Count <= 0`, sin entrada en el registro o marcadas con `FailedSlot >= 0`.

### Políticas por grupo de racks (`RackGroup`)

Cada mainframe tiene un `RackGroup` que el juego muestra en el selector del rack como `–` (Sin asignar) y letras `A–F`: el valor interno `0` es **Sin asignar** (`–`), `1 = A`, `2 = B`, `3 = C`, `4 = D`, `5 = E` y `6 = F`; valores mayores o inválidos también son **Sin asignar**. Los ajustes de grupo se guardan en el save con la letra (`group_A` … `group_F`) o como `group_unassigned`. Al cargar un save antiguo se migran automáticamente las claves numéricas (`group_0` … `group_6`) y las claves con letra desplazada de v1.5.1/v1.5.2 (`group_A` … `group_G`, `group_unassigned`) al mapeo correcto. La política del grupo tiene prioridad sobre la política normal del hub para los mainframes de ese grupo (incluido el grupo Sin asignar si se configura):

- `Auto` — usa la política normal del hub (mayoría/default).
- `Fixed role/size` — todos los mainframes del grupo buscan el mismo rol y tamaño configurados en el grupo.
- `Varied roles` — los mainframes del grupo reciben roles distintos por round-robin (`compute → inference → mining → storage`, empezando por el rol configurado), con el tamaño base del grupo.
- `Varied sizes` — los mainframes del grupo alternan el tamaño `S/L`, con el rol base del grupo.
- `Varied role + size` — los mainframes del grupo recorren las 8 combinaciones rol+tamaño, empezando por la combinación configurada, para que cada rack tenga un tipo distinto.
- `Mixed layout` — todos los mainframes del grupo usan una composición mixta de 8 bahías configurable por tipo (por ejemplo `6x L compute + 2x S storage` o `5x S inference + 2x L compute + 1x L storage`). La mezcla es **posicional**: la celda `i` define el tipo exacto que debe tener la bahía física `i`. Las bahías vacías se rellenan con el tipo de su posición y las bahías ocupadas por otro tipo se sustituyen por el tipo de su posición usando el mismo trabajo `BladeSwap`. Antes de sustituir, el blade retirado se guarda en una estantería de suministros con su misma `Instance`; si no hay ningún hueco libre en las estanterías, la sustitución no se hace y el blade se conserva en la bahía. Un blade desconocido en una bahía no se toca.

El orden de los racks dentro del grupo es estable: por nombre del mainframe y luego por nombre del actor. Los modos de grupo que no son `Auto` (`Fixed`, `Varied roles`, `Varied sizes`, `Varied role + size`, `Mixed layout`) son **estrictos**: solo instalan un blade cuyo rol y tamaño coincidan exactamente con el tipo asignado o con el tipo de la bahía en la mezcla. Si no existe ese tipo en el `Magazine` del hub ni en las estanterías, el rack espera (se registra/avisa una vez por rack y bahía) y no se instala ningún blade de otro tipo. En `Mixed layout`, si una bahía pendiente no tiene su tipo disponible pero otra sí, se instala la disponible para ir avanzando, siempre en la bahía física que le corresponde. Si una sustitución se cancela durante el staging, el blade anterior se restaura en la bahía.

Los botones de rol/tamaño del grupo muestran `(hub)` cuando el valor se hereda del hub en vez de ser un override propio del grupo. Al cambiar por primera vez un grupo de `Auto` a una política no-auto, el mod **materializa** inmediatamente el rol y tamaño efectivos del hub actual como overrides del grupo (sin pisar overrides que ya existieran); si un grupo ya estaba en una política no-auto con valores `(hub)`, se materializan al abrirlo en la UI. Así todos los mainframes del grupo usan el mismo rol/tamaño aunque el grupo tenga racks en varios hubs. `Reset group` elimina todos los overrides del grupo y vuelve a `Auto`.

## Configuración

Archivo `config.json` (los mismos valores están descritos en `mod.json` para el launcher del ModKit):

```json
{
  "enabled": true,
  "default_role": "compute",
  "default_size": "S",
  "interval": 5,
  "notify": true,
  "debug": false
}
```

| Clave | Valores | Por defecto | Descripción |
|---|---|---|---|
| `enabled` | `true` / `false` | `true` | Activa o desactiva el mod globalmente. Viene activado por defecto. |
| `default_role` | `compute`, `inference`, `mining`, `storage` | `compute` | Rol preferido para mainframes sin ningún blade. |
| `default_size` | `S`, `L` | `S` | Tamaño preferido para mainframes sin ningún blade. |
| `interval` | segundos, 1–300 | `5` | Cada cuántos segundos se buscan bahías vacías. |
| `notify` | `true` / `false` | `true` | Muestra notificaciones del juego al instalar o si no hay repuesto. |
| `debug` | `true` / `false` | `false` | Escribe detalles de selección en `UE4SS.log`. |

Los valores inválidos se normalizan a los valores por defecto (`role` y `size`) y `interval` se limita a 1–300. El mod viene **activado por defecto**; aun así, cada Bot Hub empieza con su interruptor **BladeBots: OFF** hasta que lo actives manualmente en su pestaña Tasks. `Ctrl+F7` / `data_reloaded` recarga `config.json` en caliente.

## Interfaz en el Bot Hub (por hub)

Al abrir la ventana de un **Bot Hub** en la pestaña **Tasks** aparece una sección **BLADE BOTS** (solo en el host), con el estilo visual del juego: cabecera con estado, tarjeta principal con interruptor y métricas, chips y selectores, y una tira gráfica de 8 bahías para las mezclas. Los ajustes son por hub y se guardan en los datos del save del ModKit (`DCTMods/_saves/BladeBots/<slot>.json`):

- **Cabecera** — muestra `BLADE BOTS` con una píldora `Activo` / `Desactivado`. `Usar valores globales` aparece a la derecha solo cuando el hub tiene overrides.
- **Blade Bots ON / OFF** — interruptor dentro de la tarjeta principal. Activa o desactiva solo las instalaciones de bahías vacías de ese hub. Los hubs nuevos empiezan en **OFF** por defecto. No afecta a los reemplazos por fallo del juego. Debajo se muestran tres métricas: blades repuesto (`hub · estanterías`), bahías vacías detectadas en sus `Targets` y estado de la tarea **Blade swaps** del juego.
- **Valores del hub** — `Policy` con selector segmentado `Majority + default` (mayoría blueprint/rol, con fallback a los defaults) o `Default only` (siempre usa rol y tamaño por defecto del hub; es estricto: si no hay un blade de ese rol y tamaño en el hub/estanterías, espera y no instala otro tipo); `Role` con chips `Compute`, `Inference`, `Mining`, `Storage` (traducidos al español); y `Size` con `S` / `L`.
- **Use global defaults** — borra los overrides del hub y vuelve a `config.json`.
- **GROUP POLICIES** — sección para configurar políticas por `RackGroup` de los mainframes del hub (el juego tiene los grupos `A–F` con valores internos `1–6`; el valor `0` o inválido es **Sin asignar**):
  - **Group** — selector con flechas que recorre los grupos de racks presentes en el hub, mostrando la letra y cuántos mainframes tiene en total (`Group A (10 racks)`, `Group E (6 racks)`), y mostrando **Sin asignar** al final (`Unassigned (8 racks)` / `Sin asignar (8 racks)`).
  - **Policy** — selector con flechas: `Auto (hub)`, `Fixed role/size`, `Varied roles`, `Varied sizes`, `Varied role + size` o `Mixed layout`.
  - En `Auto` solo se muestra una línea con los valores efectivos del hub (`Usa los valores del hub: Compute · L`); los controles de rol, tamaño y mezcla se ocultan.
  - **Role / Size del grupo** — chips y selección directa cuando la política no es `Auto`. La etiqueta lleva `(hub)` si el valor se hereda del hub.
  - **Mixed layout** — tira gráfica de 8 celdas de bahía como en el mainframe: cada celda muestra el número de bahía, el rol abreviado y el tamaño, con color por rol; la bahía seleccionada se resalta en acento. Cada celda corresponde a la bahía física `Stock.Bays[i]`. Debajo se edita la bahía seleccionada con chips de rol y tamaño, se muestra el resumen (`Mix: 7× Compute L, 1× Storage L`) y `Reset mix` vuelve a 8 bahías del rol/tamaño base.
  - **Reset group** — aparece cuando hay overrides del grupo y los borra todos, incluida la mezcla.
  - Las políticas de grupo se guardan por save (`DCTMods/_saves/BladeBots/<slot>.json`) y se comparten entre hubs si un mismo grupo tiene mainframes en varios hubs.
- Además se muestra un aviso dentro de la tarjeta principal si el mod está desactivado globalmente o si la tarea **Blade swaps** del propio Bot Hub está apagada en la pestaña **Tasks**.

El mod también respeta el bit de la tarea **Blade swaps** (`hub.Tasks`, bit 64) del panel del Bot Hub: si esa tarea está desactivada en el juego, BladeBots no encola instalaciones en ese hub.

## Cómo funciona por dentro (hallazgos de la Fase 0)

- Las bahías de un mainframe están en `mainframe.BladeRepair.Stock.Bays` (array de `DCTItemStack`: `Item`, `State`, `Count`, `Instance`). No están en `DCTMainframe.Slots`.
- Un cambio de blade pendiente es `mainframe.BladeRepair.State.Job = 14` (`BladeSwap`), con `State.Slot` (índice 0-based), `State.BayItem` (`BladeS`/`BladeL`) y `SwapReference` (copia `DCTBlade` del blade retirado/referencia).
- El juego elige el repuesto del `hub.Magazine` comparando su entrada del registro (`Size`, `Role`, `Blueprint`, `Parts`...) con `SwapReference`. No usa `State.BayItem` para elegir el tamaño.
- El `SwapReference` se rellena a partir del cambio que el componente de reparación ve en la bahía en su siguiente actualización periódica (medido: hasta ~0,5 s). Por eso el mod pone el descriptor del repuesto elegido en la bahía vacía durante ~1 s (y además comprueba que el reloj del mundo haya avanzado), y después limpia la bahía y pone `State.Job = 14` en la misma operación. Así el juego registra exactamente ese repuesto como `SwapReference` y su propio bot lo recoge e instala.
- Si durante ese ~1 s aparece un fallo real, el repuesto ya no está en el hub o la bahía cambia, el mod cancela el staging y deja la bahía como estaba (incluido el blade anterior si se estaba sustituyendo una bahía ocupada).

## Límites y notas de seguridad

- **Solo host:** en co-op los invitados no ejecutan ninguna acción.
- **Solo `Targets`:** no se toca ningún mainframe que no esté listado en el `Targets` de un hub.
- **Solo inventario existente:** no se fabrican ni encargan blades; se usan los del `Magazine` del hub y los de las estanterías (`DCTSupplyShelf`). Si no hay ninguno compatible, se avisa una vez y no se hace nada. Al usar uno de estantería se pasa al `Magazine` del hub para que el bot del juego lo pueda recoger. Los blades sanos retirados al sustituir en `Mixed layout` se devuelven a un hueco libre de una estantería; si todas están llenas, no se sustituye el blade.
- **Estanterías:** se revisan todas las estanterías de suministros (`DCTSupplyShelf` / `BP_DCT_SupplyShelf_C`) del mundo; no hay afinidad por distancia al hub.
- **Un trabajo por hub:** evita quedarse sin repuestos reservados y deja prioridad a los fallos reales.
- **Bahías implícitas / mainframes nuevos:** cada mainframe tiene 8 bahías, pero el juego puede guardar `BladeRepair.Stock.Bays` con menos de 8 entradas si aún no se han usado. El mod cuenta las entradas que faltan como bahías vacías y, justo antes de instalar, añade las entradas vacías necesarias hasta 8 copiando una `DCTItemStack` limpia de otra bahía o del `Magazine` de un hub. Así también rellena mainframes nuevos con `Bays=[]` o parciales. La sección del Bot Hub muestra `Empty bays` contando esas bahías implícitas.
- **Sin tocar otros mods:** no modifica ajustes globales como `BladeMeanMinutes` ni `MinSecondsBetweenBladeFailures`.
- Tras cambiar de partida o mundo se limpia todo el estado en memoria; los ajustes por hub se guardan en los datos del save del ModKit, no en la partida directamente.

## Pruebas

El mod registra pruebas dentro del juego para la lógica pura (normalización de configuración, mayoría blueprint/rol, default de mainframe vacío, fallback A, desempates, ajustes por hub, ajustes/ciclos de variedad por grupo, planificación de mezclas mixtas, selección estricta de grupo, emparejamiento de estanterías y bit de la tarea Blade swaps). Se ejecutan con la herramienta MCP `run_tests` del ModKit (`DCT.test`).

Además se validó en la partida de prueba:

- El juego acepta `BladeS` en un mainframe de bahías L y viceversa.
- El trabajo `BladeSwap` iniciado por el mod hace que un bot del hub correcto retire el blade del `Magazine`, lo lleve e instale en la bahía vacía.
- La selección por mayoría de blueprint/rol elige el repuesto correcto y el fallback por rol/tamaño instala un blade de otro tamaño cuando no hay del tipo mayoritario.
- Un fallo real (`BladeRepair.State.Job = 14` con bahía en `State = 1`) se resuelve por el juego; si falta el blade compatible en el hub, el mod lo busca en las estanterías y lo mueve al `Magazine`.
- En mainframes nuevos con `Stock.Bays` vacío o parcial, el mod añade la entrada de bahía que falta y el bot del hub instala el blade en ella.
- Se comprobó en partida la lectura/escritura de `Compartments[].Stacks[]` de las estanterías y que `OnRep_Compartments`/`OnRep_Hub` son invocables; la transferencia completa de estantería a `Magazine` se probó en simulación junto con la lógica de emparejamiento.

## Registro

Con `debug: true`, `UE4SS.log` muestra líneas con prefijo `[BladeBots]`: perfil detectado del mainframe, repuesto elegido, ranking y motivo de cancelación si lo hay.
