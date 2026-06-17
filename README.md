# git-lex-kit-pool

Substrate-layer ontology for [Pool](https://github.com/repolex-ai/pool) — the
content-addressed media + RDF graph + vector index backend that ships
alongside git-lex.

## What it is

A small ontology giving Pool's own predicates an ontology home:

```
pool:Blob       cid · blobPath · createdAt · mimeType
  ├── pool:Image    + width · height
  └── pool:Document + pageCount
```

The gate principle (every predicate has an ontology home or it doesn't
reach the graph) applies at the substrate layer too. This kit is what
makes that true for Pool itself.

## Why base-tier

Pool is part of the Subtexture substrate alongside git-lex. Every soul-repo
should be able to reason about Blob/Image/Document predicates whether or
not it actively runs Pool. The ontology cost is small; the alternative —
agents queryable about images but missing the vocabulary — is worse.

## Namespace

```
https://repolex.ai/ontology/kit/pool/
```

Matches the `kit/<name>/` convention used by `kit-soul` and `kit-copia`.

## Status

v0.1.0 — initial scaffold. Not yet wired into Pool's runtime (Pool still
emits to `https://repolex.ai/ontology/pool/`). The migration to the
canonical namespace is tracked separately and will require a re-walk on
existing Pool indexes (the same drop+reload pattern used for vestigial
namespace migrations).

## See also

- [Pool](https://github.com/repolex-ai/pool) — the binary that uses this kit
- [git-lex](https://github.com/repolex-ai/git-lex) — the kit host
- `pool/docs/2026_06_17_POOL_AS_SUBSTRATE.md` — the design doc that
  motivates this kit
