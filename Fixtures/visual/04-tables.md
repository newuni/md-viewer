# Tablas

## Tabla simple

| Nombre | Rol | Estado |
| --- | --- | --- |
| Ana | Desarrolladora | Activa |
| Luis | QA | De vacaciones |
| Marta | PM | Activa |

## Alineación

| Izquierda | Centro | Derecha |
| :--- | :---: | ---: |
| texto | texto | 1 |
| texto más largo | centrado | 1.234,56 |
| a | b | 99.999,00 € |

## Contenido rico en celdas

| Función | Descripción | Ejemplo |
| --- | --- | --- |
| `render(markdown:)` | Devuelve el HTML **completo** del documento. | [Ver código](https://example.com) |
| `renderNativeDocument` | Devuelve un *NSAttributedString* para la vista nativa, con encabezados y offsets para la tabla de contenidos. | ~~obsoleto~~ |
| Emoji | ✅ listo · ⚠️ revisar · ❌ fallo | 🚀 |
| Vacía | | |

## Tabla ancha

| ID | Cliente | Proyecto | Fase | Inicio | Fin | Horas | Importe | Responsable | Notas |
| --- | --- | --- | --- | --- | --- | ---: | ---: | --- | --- |
| 1 | Acme | Portal | Análisis | 2026-01-10 | 2026-02-01 | 120 | 9.600 € | Ana | Sin incidencias |
| 2 | Globex | App móvil | Desarrollo | 2026-02-02 | 2026-05-30 | 860 | 68.800 € | Luis | Riesgo en integración con pasarela de pago |
| 3 | Initech | ETL | Soporte | 2026-06-01 | 2026-12-31 | 240 | 19.200 € | Marta | Revisión trimestral |

Párrafo después de la tabla.
