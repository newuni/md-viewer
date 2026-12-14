---
title: Proyecto de ejemplo
description: Un README realista con todo tipo de elementos.
tags: [markdown, demo, visual]
---

# Proyecto de ejemplo

![Build](https://img.shields.io/badge/build-passing-brightgreen) ![License](https://img.shields.io/badge/license-MIT-blue)

Herramienta de ejemplo para comprobar cómo se ve un README típico de GitHub.

## Índice

1. [Instalación](#instalación)
2. [Uso](#uso)
3. [Configuración](#configuración)
4. [Preguntas frecuentes](#preguntas-frecuentes)

## Instalación

```bash
brew install ejemplo
ejemplo --version
```

> [!NOTE]
> Requiere macOS 14 o superior.

## Uso

| Comando | Descripción |
| --- | --- |
| `ejemplo init` | Crea la configuración inicial |
| `ejemplo run --watch` | Ejecuta y vigila cambios |

Imagen local relativa al documento:

![Banner del proyecto](assets/banner.svg)

Imagen local que no existe (debe degradar bien):

![Captura de pantalla](docs/captura.png)

## Configuración

<details>
<summary>Opciones avanzadas</summary>

- `timeout`: segundos de espera (por defecto `30`).
- `retries`: reintentos (por defecto `3`).

</details>

## Preguntas frecuentes

**¿Funciona sin conexión?**
Sí, salvo los diagramas Mermaid, que se cargan desde una CDN.

**¿Puedo contribuir?**
Claro: abre un *issue* o una *pull request*.

---

<p align="center">Hecho con ❤️ en Bilbao</p>
