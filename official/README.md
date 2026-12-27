# Blade Bots — migración oficial (DataCenter Tycoon 1.0.3)

Esta carpeta contiene el inicio de la migración al sistema oficial de mods. El mod Lua de la raíz del repositorio queda como implementación legacy para UE4SS.

## Estado

- [x] `mod.json` con el esquema oficial de 1.0.3.
- [x] Textos en `lang/en.json` y `lang/es.json`.
- [x] Activación por defecto desactivada (`enabled: false`).
- [x] Multiplayer `all`, `gameplay: true`, `game_version: "1.0.3"`.
- [ ] Proyecto DCT ModKit 1.0.3 / UE 5.8 con Blueprints.
- [ ] Lógica de negocio y datos de guardado en Blueprint.
- [ ] Widget propio de interfaz.
- [ ] `preview.png` y Publicación en Workshop.

La parte de Blueprint no se puede generar en este entorno porque requiere Unreal Engine 5.8 y el DCT ModKit 1.0.3. El siguiente paso es abrir el ModKit en el equipo con UE 5.8, crear el mod `BladeBots` desde **DataCenter Tycoon Mods > New mod** y copiar aquí los datos.

## Estructura

```
official/
  BladeBots/
    Mod/
      mod.json
      lang/
        en.json
        es.json
```

El contenido de `official/BladeBots/Mod/` se copia en:

```
<DCTModKit>/Plugins/Mods/BladeBots/Mod/
```

El ModKit añadirá automáticamente los campos `scripts` y `content` al `mod.json` y generará `Paks/` y el `.uplugin` al empaquetar. No hay que escribir esos campos a mano.

## Crear el proyecto en el ModKit

1. Instalar **Unreal Engine 5.8** y descomprimir **DCT ModKit 1.0.3**.
2. Abrir `AITycoon.uproject`.
3. **DataCenter Tycoon Mods > New mod**: id `BladeBots`, nombre `Blade Bots`, autor `zaidac`.
4. Copiar `official/BladeBots/Mod/mod.json` y `official/BladeBots/Mod/lang/` en `Plugins/Mods/BladeBots/Mod/`, sobrescribiendo los de ejemplo.
5. Crear los Blueprints y la UI siguiendo [BLUEPRINT_PORT.md](../BLUEPRINT_PORT.md).
6. **DataCenter Tycoon Mods > Package mod > BladeBots**.

## Comprobar el paquete

```bash
python3 tools/validate_official_mod.py official/BladeBots/Mod
```

El validador comprueba el esquema de `mod.json`, los textos, que el mod venga desactivado por defecto y que no haya ficheros no permitidos en el paquete.
