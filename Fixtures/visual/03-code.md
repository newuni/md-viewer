# Bloques de código

Código en línea dentro de un párrafo: `let renderer = MarkdownRenderer()`.

## Swift

```swift
import Foundation

/// Renders a Markdown document.
struct Renderer: Sendable {
    let theme: Theme
    private var cache: [String: Int] = [:]

    func render(_ markdown: String) async throws -> String {
        guard !markdown.isEmpty else { return "" }
        let count = markdown.count * 2 + 42 // comentario en línea
        return "Rendered \(count) characters"
    }
}
```

## TypeScript

```ts
interface User { id: number; name: string; roles?: string[] }

export async function fetchUser(id: number): Promise<User | null> {
  const res = await fetch(`/api/users/${id}`, { headers: { Accept: "application/json" } });
  if (!res.ok) return null; // 404 u otro error
  return (await res.json()) as User;
}
```

## Python

```python
from dataclasses import dataclass

@dataclass
class Point:
    x: float
    y: float = 0.0

def distance(a: Point, b: Point) -> float:
    """Distancia euclídea."""
    return ((a.x - b.x) ** 2 + (a.y - b.y) ** 2) ** 0.5
```

## Shell

```bash
#!/usr/bin/env bash
set -euo pipefail
for f in *.md; do
  echo "Procesando $f"   # comentario
  md-viewer --export-html "$f" -o "${f%.md}.html"
done
```

## SQL

```sql
SELECT u.id, u.name, COUNT(o.id) AS orders
FROM users u
LEFT JOIN orders o ON o.user_id = u.id
WHERE u.created_at >= '2026-01-01'
GROUP BY u.id, u.name
HAVING COUNT(o.id) > 3
ORDER BY orders DESC;
```

## JSON y YAML

```json
{
  "name": "md-viewer",
  "version": "0.1.27",
  "features": ["mermaid", "quicklook", "toc"],
  "signed": false
}
```

```yaml
name: CI
on: [push, pull_request]
jobs:
  build:
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v7
```

## Diff

```diff
- let html = sanitizeWithRegex(raw)
+ let html = HTMLSanitizer.sanitize(raw)
  return html
```

## Sin lenguaje y con línea muy larga

```
Bloque sin lenguaje declarado. La siguiente línea es muy larga y debería mostrar desplazamiento horizontal o un corte de línea cuidado, pero nunca salirse del bloque: 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789 0123456789
```

## Bloque indentado (estilo clásico)

    Código indentado con cuatro espacios.
    Segunda línea.
