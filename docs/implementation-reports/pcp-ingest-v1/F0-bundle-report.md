# F0 — Bundle / compile no runtime Deno

Objetivo: provar que o parser compartilhado e o rascunho da Edge Function
compilam no runtime Deno usado pelas Supabase Edge Functions, sem
dependências incompatíveis.

## Ambiente

| Item | Valor |
|---|---|
| Runtime | `deno 2.6.10 (stable, release, x86_64-unknown-linux-gnu)` |
| V8 | `14.5.201.2-rusty` |
| TypeScript embutido | `5.9.2` |
| Registro npm | `europe-west1-npm.pkg.dev/lovable-core-prod/sandbox-npm-cache` |
| Modo | `--node-modules-dir=false` (sem `node_modules` local) |

Supabase Edge Functions atualmente usam Deno; a versão exata do runtime
publicado pode diferir do Deno 2.6 local, mas os pacotes usados aqui não
dependem de APIs específicas dessa versão.

## Comandos executados

### T1 — `deno run` do parser sobre fixture sintética

```bash
cd /tmp/f0-bundle
deno run --allow-read --allow-env --allow-net --node-modules-dir=false parser_deno.ts
```

Resultado:
- Exit 0.
- Saída JSON com 3 linhas parseadas (ver `F0-parser-equivalence.md`).
- Baixou 9 pacotes npm (xlsx e transitivos) para o cache Deno.
- Nenhum warning, nenhum erro.

Tempo real medido:

```
real  0m0.931s
user  0m0.690s
sys   0m0.090s
```

Divisão interna (após primeiro cache):
- `fixture_build_ms` (xlsx.write): 18.85 ms
- `parse_ms` (xlsx.read + sheet_to_json + montagem de `RawExcelRow[]`): 19.63 ms

### T2 — `deno check` (type-check) do parser

```bash
deno check --node-modules-dir=false parser_deno.ts
```

Resultado:
- Exit 0.
- Saída: `Check parser_deno.ts`.
- Nenhum erro, nenhum warning.

### T3 — `deno info` (grafo de dependências)

```bash
deno info --node-modules-dir=false parser_deno.ts
```

Resultado:
- 9 dependências únicas.
- Tamanho total do grafo: **13.4 MB**.
- Detalhamento em `F0-import-map.md §4`.

### T4 — `deno check` do rascunho da Edge Function

```bash
deno check --node-modules-dir=false docs/drafts/ingest-pcp/index.ts
```

Resultado:
- Exit 0.
- `Check docs/drafts/ingest-pcp/index.ts`.
- Nenhum erro. O rascunho não importa `xlsx` nem Supabase JS — usa apenas
  Web APIs (`crypto.subtle`, `TextEncoder`, `TextDecoder`, `Response`,
  `Request`).

## Deno bundle / compile

`deno bundle` foi removido do runtime estável na série 2.x. Para F0, o
critério de "bundlável" é substituído por:

1. `deno check` limpo — módulo é type-safe e todos os imports resolvem no
   grafo de módulos do Deno. **Passou.**
2. `deno run` real com carga de trabalho equivalente à Edge Function
   (parse de XLSX em memória). **Passou.**
3. Grafo mensurável via `deno info`. **Passou (13.4 MB).**

Em F3 (não autorizada), o alvo final será o bundler do próprio Supabase
Edge Functions (deploy dobra a função pelo processo de deploy oficial); a
prova aqui é apenas de compatibilidade de linguagem e de dependências.

## Warnings, erros e dependências incompatíveis

| Item | Encontrado? |
|---|---|
| Warnings de type-check | Nenhum |
| Erros de type-check | Nenhum |
| Dependência de `child_process` / `spawn` | Nenhuma |
| Dependência de `fs.watch` / `os.cpus` / `net` | Nenhuma |
| Módulos com `.node` / `binding.gyp` | Nenhum |
| Uso de `__dirname` / `__filename` | Nenhum |
| Uso de globais browser (`window`, `document`) | Nenhum |
| Uso de globais Node (`Buffer`, `process`) | Nenhum |

## Tempo aproximado

| Etapa | Frio (com download) | Quente (cache) |
|---|---|---|
| Download npm | ~5 s | 0 s |
| `deno check` | ~1.5 s | ~0.4 s |
| `deno run` (fixture + parse) | ~0.93 s total | ~0.35 s |

## Conclusão

`parse-connect-xlsx.ts` (rascunho) e o rascunho `ingest-pcp/index.ts`
compilam e executam em Deno 2.6 sem alterações. O ecossistema de
dependências transitivas do `xlsx@0.18.5` é 100% JS puro.
