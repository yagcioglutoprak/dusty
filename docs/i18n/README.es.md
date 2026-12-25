<div align="center">

<img src="../../Dusty/Dusty/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="96" height="96" alt="">

# Dusty

**Un limpiador para Mac que te dice cuánto espacio recuperas de verdad.**

Gratis y de código abierto. Vive en tu barra de menús.

[English](../../README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [Deutsch](README.de.md) · **Español** · [Français](README.fr.md) · [Русский](README.ru.md)

<br>

<img src="../screenshots/demo.gif?v=5" width="480" alt="Dusty">

</div>

## En pocas palabras

- **Números reales.** En un Mac, muchos archivos comparten espacio. Dusty cuenta lo que el disco recupera, no lo que aparenta una carpeta.
- **Dile cuánto necesitas.** "Liberar 50 GB", y Dusty elige lo que menos vas a echar de menos, te lo enseña y para al llegar a 50.
- **No toca lo que está en uso,** por ningún programa, no solo por una lista de apps.
- **Te dice qué pasa después.** Cada cosa lleva su nota: vuelve sola, se descarga otra vez, se compila otra vez o no vuelve.
- **30 segundos para cambiar de idea.** Un clic lo devuelve todo a su sitio.
- **Solo puede tocar basura.** Borra de una lista fija de carpetas que cualquiera puede leer. Tus documentos, fotos y correo quedan fuera de su alcance.
- **No cuesta nada.** Licencia MIT, sin cuenta y sin telemetría.

## Instalación

```bash
brew install --cask yagcioglutoprak/tap/dusty
```

O descarga `Dusty.dmg` de la [última versión](https://github.com/yagcioglutoprak/dusty/releases/latest). Está firmado y notarizado por Apple. Necesita macOS 13 o posterior y se actualiza solo.

## Por qué los números son distintos

En el Mac del desarrollador, el almacén de `pnpm` parece ocupar 8,2 GB. Borrarlo libera 0,3 GB, porque los proyectos usan los mismos bloques del disco. La caché de `uv` parece ocupar 26 GB y libera 7,8 GB. Dusty pregunta a APFS qué bloques no usa nadie más, y nunca cuenta una carpeta dos veces.

## Qué limpia

| Lista | Qué contiene | Después de limpiar |
| --- | --- | --- |
| **Seguro de limpiar** | Cachés de apps y navegadores, apps basadas en Chromium (Slack, Discord, VS Code…) y registros | Tus apps lo vuelven a crear solas |
| **Archivos de desarrollo** | Xcode, npm, Yarn, pnpm, pip, uv, Cargo, Go, Homebrew, Gradle, CocoaPods, navegadores de pruebas, JetBrains, Android Studio y más | Se descarga o se compila otra vez cuando hace falta |
| **Tú decides** | Papelera, instaladores antiguos, simuladores, archivos de Xcode, modelos de IA, instantáneas de Time Machine y carpetas de compilación de proyectos antiguos | Nada está marcado de antemano |

## Terminal

```bash
dusty scan              # ver qué se puede ir
dusty free 20GB         # plan para liberar 20 GB, sin borrar nada
dusty free 20GB --yes   # hacerlo
```

Más detalles, reglas de seguridad y preguntas frecuentes: [README en inglés](../../README.md).
