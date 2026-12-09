# Kancerbero — Guía de usuario

Guía funcional en inglés para usuarios finales. No sustituye a la documentación técnica de `docs/` (en español): explica qué muestra cada pantalla, cómo interpretar los datos y qué flujos existen.

## Abrirla

```bash
open guide/index.html
```

Es una página HTML autocontenida (CSS y JS inline). Las capturas viven en `guide/assets/` como WebP (1600 px) y los iconos del Dock como PNG.

## Mantenimiento

- El contenido verifica las etiquetas reales contra `Sources/Kancerbero/Localizable.xcstrings`.
- Las cifras (ventana activa 10 s, 120 muestras de Traffic, 60 de I/O, 12 h de batería, ~500 consultas DNS) deben revisarse si cambian en el código.
- El orden de pestañas de Disk es `I/O · Volumes · Filesystems · Analyzer`.
- "Daemon" se usa en dos sentidos: servicios launchd (sección Daemons) y el background helper de Kancerbero (System status).

## Procedencia de las capturas

Las capturas principales se generaron con el modo headless de la app, desde una copia firmada con Developer ID en `/Applications` para que la extensión de filtro y el daemon estuvieran activos:

```bash
xcodebuild -project Kancerbero.xcodeproj -scheme Kancerbero \
  -configuration Release -derivedDataPath build build

# Copia temporal en /Applications para que la activación del filtro sea válida
cp -R build/Build/Products/Release/Kancerbero.app "/Applications/Kancerbero Capture.app"

APP="/Applications/Kancerbero Capture.app"
"$APP/Contents/MacOS/Kancerbero" --screenshot guide/assets/networking.webp \
  --section networking --tab connections --screenshot-size 1440x900 \
  --screenshot-delay 6 --cards-expanded
# ...resto de secciones con --section, --tab, --disk-tab y --applications-tab
```

Después se redimensionaron a 1600 px y se convirtieron con `cwebp -q 90`.

- `disk-analyzer.webp` procede de `articulos/images/kancerbero-disk-analyzer.png`, recortado para eliminar la barra de controles antigua (la UI actual usa Cloud/NAS/USB en lugar de Cross mounts).
- `filter-approval.webp` procede de `articulos/images/kancerbero-allow-deny.png` y usa la apariencia clara; el resto son capturas oscuras.
- Las capturas muestran datos reales de un Mac (procesos, IPs, rutas). Revísalas antes de compartir la guía fuera del equipo.

Si se regeneran, mantener los nombres de archivo para no tocar el HTML. Para volver a activar el filtro tras retirar la copia temporal, abrir la app instalada en `/Applications` y comprobar `System status`.
