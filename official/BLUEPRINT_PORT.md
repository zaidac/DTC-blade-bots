# Port de Blade Bots a Blueprint (DCT ModKit 1.0.3)

Especificación de la parte que debe construirse en Unreal Engine 5.8. La lógica de referencia es `main.lua` y `bladebots_ui.lua` en la raíz del repositorio (versión legacy UE4SS).

## 1. Blueprints a crear

En `Plugins/Mods/BladeBots/Content/BladeBots/`:

- `BP_BladeBots_Script` — hijo de `DCT Mod Script`. Contiene el estado, el ciclo de vida, el escaneo y la lógica.
- `BP_BladeBots_UIHost` — actor ligero creado desde `On Mod Started`; crea el widget, lo añade al viewport y gestiona la apertura/cierre y el input.
- `WBP_BladeBots` — ventana UMG propia del mod (no se inyecta en el panel del Bot Hub).
- Blueprints auxiliares/structs si se necesita:
  - `S_BladeCandidate`
  - `S_BladeProfile`
  - `S_BladeTarget`
  - `S_BladeRegistryInfo`
  - `S_HubSettings`
  - `S_GroupSettings`
  - `S_RuntimeJob`

### Class defaults de `BP_BladeBots_Script`

- `bRunOnClients = false`.
- `TickInterval = 0.5`.
- No usar hooks de UE4SS.

## 2. Ajustes globales

Leer con `Get Mod Setting Bool/Number/String`:

| Ajuste | Tipo | Default | Uso |
|---|---|---|---|
| `enabled` | bool | `false` | Si está desactivado, el mod no escanea ni instala. |
| `default_role` | choice | `compute` | Rol para mainframes vacíos. |
| `default_size` | choice | `S` | Tamaño preferido para mainframes vacíos. |
| `interval` | number | `5` | Segundos entre escaneos (1..300). |
| `notify` | bool | `true` | Toasts de instalación/aviso. |
| `debug` | bool | `false` | Log detallado. |

Normalización en Blueprint: rol inválido -> `compute`; tamaño inválido -> `S`; intervalo -> clamp 1..300.

## 3. Datos persistentes (`Set Mod Data` / `Get Mod Data`)

No existe acceso a `DCTMods/_saves`. Los ajustes por hub y por grupo se guardan en el save con las claves:

- `bladebots.hub.<hub_number>` -> JSON:
  - `enabled` (bool opcional)
  - `policy` (`auto` | `default`)
  - `default_role`
  - `default_size`
- `bladebots.group.<group_key>` -> JSON:
  - `mode` (`auto` | `fixed` | `roles` | `sizes` | `both`)
  - `default_role`
  - `default_size`
  - `group_key`: `group_A` ... `group_F` o `group_unassigned`.
- `bladebots.version` -> `"2"`.

Leer en `On Mod Started(bLoadedSave)`; escribir en `On Saving` y al modificar ajustes desde el widget. Respetar límites oficiales: 512 claves y 16 000 caracteres por valor.

## 4. Eventos

- `On Mod Started(bLoadedSave)`:
  - cargar datos del save;
  - resetear estado de runtime;
  - crear `BP_BladeBots_UIHost`;
  - programar el primer escaneo.
- `On Tick(DeltaSeconds)`:
  - solo si `HasAuthority`;
  - actualizar staging/inflight (sustituye `DCT.after`/`os.time`);
  - ejecutar `scan` cada `interval` segundos.
- `On Saving`: volcar ajustes por hub/grupo con `Set Mod Data`.
- `On Mod Stopped`: limpiar staging pendiente y destruir/ocultar el widget.

No se necesita `bRunOnClients`. En co-op, el host actúa y el cliente solo tiene el mod instalado por `multiplayer: "all"`.

## 5. Acceso al mundo (Fase 0)

Validar en el ModKit antes de portar todo:

- localizar `DCTBotHub`, `DCTMainframe`, `DCTSupplyShelf` / `BP_DCT_SupplyShelf_C` (`Get All Actors Of Class` o `Get Built Actors`);
- localizar `DCTBladeRegistryComponent` y leer `BladeS.Items[].Blade`: `ID`, `Size`, `Role`, `Blueprint`, `Parts`, `FailedSlot`;
- leer `hub.Magazine`, `hub.Targets`, `hub.Tasks`, `hub.Number`;
- leer `mf.RackGroup`, `mf.RackName`, `mf.SwapReference`;
- leer `mf.BladeRepair.State` (`Job`, `Slot`, `BayItem`, `Level`, `Flags`, `Bits`, `Layout`);
- leer `mf.BladeRepair.Stock.Bays` y `shelf.Compartments[].Stacks[]`;
- escribir con `Set Object Value` (o propiedades Blueprint) campos de `DCTItemStack`;
- añadir nuevas entradas a `Magazine` y `Bays`;
- invocar `OnRep_Compartments` / `OnRep_Hub` o el mecanismo que corresponda;
- comprobar replicación host -> cliente en co-op.

Si algún acceso no es posible desde Blueprint, documentar el bloqueo antes de continuar.

## 6. Lógica a portar

### Funciones puras

Portar con las mismas reglas que `main.lua`:

- `normalize` (config);
- `majority_profile`: mayoría por `(Blueprint, Role)`, tamaño mayoritario, desempates por rol/tamaño por defecto y nombre de blueprint;
- `make_target`;
- `rank_candidate` (ranking 0..8);
- `choose_blade`;
- `strict_candidates`;
- `group_type_for`: `fixed`, `roles`, `sizes`, `both`;
- `group_rack_index` (orden estable por nombre de mainframe/fName);
- `effective_hub`, `effective_group`, `ensure_group_defaults`;
- `blade_matches_ref`.

### Lectura del mundo

- `read_registry_map`;
- `read_hub_blades`;
- `read_shelf_blades`;
- `read_rack_profile`;
- `unique_hub_mainframes`;
- `first_empty_bay` y bahías implícitas hasta 8;
- `pending_repair_reference`;
- `hub_group_info`;
- contadores de repuestos y bahías vacías;
- `hub_task_enabled` (bit 64 de `hub.Tasks`).

### Mutaciones

- `move_shelf_blade_to_hub`: mover una pila de estantería al `Magazine` del hub y descontar de la estantería;
- `ensure_bay_entries`: añadir entradas vacías hasta 8 copiando un `DCTItemStack` donante;
- `set_bay`;
- `stage_job`: poner el spare elegido en la bahía vacía durante ~1 s;
- `trigger_staged`: limpiar la bahía y escribir `BladeRepair.State` (`Job=14`, `Slot`, `BayItem`, `Level`, `Flags`, `Bits`, `Layout`) en el mismo paso;
- `abort_staged`;
- `update_runtime`;
- `process_hub`:
  - primero suministrar blades de estantería para reparaciones pendientes;
  - si hay fallo real o trabajo pendiente, no encolar trabajo nuevo;
  - un trabajo nuevo por hub a la vez;
  - no tocar mainframes fuera de `Targets`;
  - políticas estrictas de grupo y `Default only`;
- `scan`.

### Advertencias y notificaciones

- `Show Mod Toast(Text, bWarning, bAllPlayers=false)` solo si `notify` está activo.
- Textos vía `Get Mod Text` con las claves de `lang/en.json` y `lang/es.json`.
- Registro detallado en `DCTMods.log` si el ModKit lo permite; si no, usar `Print String` en desarrollo.

## 7. Widget propio `WBP_BladeBots`

No inyectar nada en `DCTBotPanelWidget`.

### Apertura

- `BP_BladeBots_UIHost` crea `WBP_BladeBots` y lo añade al viewport.
- Apertura recomendada: botón flotante discreto `Blade Bots` visible solo en el host.
- Opcional si la Fase 0 lo permite: tecla configurable para abrir/cerrar.
- Al abrir: mostrar cursor e input de interfaz. Al cerrar: devolver el input al juego.
- Al `On Mod Stopped`: quitar el widget del viewport y limpiar referencias.

### Contenido

- Selector de hub (todos los hubs de la partida; el más cercano como opción inicial).
- ON/OFF del hub.
- Policy: `Mayoría + default` / `Default only`.
- Default role y default size.
- `Usar valores globales`.
- Estado: repuestos en `Magazine`, repuestos en estanterías, bahías vacías, tarea `Blade swaps`.
- Sección de grupos:
  - selector de grupo `A–F` y `Sin asignar` con número de racks;
  - política `Auto (hub)`, `Fixed role/size`, `Varied roles`, `Varied sizes`, `Varied role + size`;
  - rol y tamaño base del grupo (con indicador `(hub)` cuando se hereda);
  - `Reset grupo`.
- Avisos:
  - mod desactivado globalmente;
  - tarea `Blade swaps` apagada en el hub.

El widget solo escribe a través de funciones del script; el script sigue siendo el dueño del estado y el único que llama a `Set Mod Data`.

## 8. Pruebas mínimas en 1.0.3

1. Instalación limpia en `%LOCALAPPDATA%\AITycoon\Saved\Mods\BladeBots`; aparece en Mods > Installed; permiso "Community content".
2. Partida nueva con el mod: viene desactivado por defecto; activarlo desde Mods.
3. Bahía vacía + spare en hub -> staging -> `BladeSwap` -> instalado.
4. Spare solo en estantería -> se mueve al `Magazine` -> se instala.
5. Reparación pendiente real: prioridad y suministro desde estantería.
6. Mainframe nuevo con `Bays` vacío o parcial.
7. Políticas por hub y por grupo; modos estrictos; reset; materialización.
8. Guardar/cargar: ajustes por hub/grupo persistentes.
9. Co-op host + cliente con misma versión.
10. Revisar `DCTMods.log` sin errores.
