# Diagramas Mermaid

Texto antes del diagrama.

```mermaid
flowchart LR
    A[Markdown] --> B{¿Mermaid?}
    B -->|No| C[Vista nativa]
    B -->|Sí| D[WebView]
    D --> E[Diagrama]
```

## Secuencia

```mermaid
sequenceDiagram
    participant U as Usuario
    participant A as App
    participant R as Renderer
    U->>A: Abre fichero.md
    A->>R: prepareNativeDocument
    R-->>A: documento
    A-->>U: Vista renderizada
```

Texto después de los diagramas, con una tabla:

| Motor | Uso |
| --- | --- |
| Nativo | Documentos sin diagramas |
| HTML | Documentos con Mermaid |
