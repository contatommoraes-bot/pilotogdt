# F0 — Mapa de imports e compatibilidade

Fase autorizada: **F0 (prova de compatibilidade Deno + equivalência do parser)**.
Fases posteriores permanecem **não autorizadas**.

Este relatório é read-only. Nenhum arquivo do runtime foi modificado por F0.

## 1. Arquivos analisados

| Caminho | Papel |
|---|---|
| `src/lib/import/adapters/connect.ts` | Adaptador: `RawExcelRow[]` → `NormalizedAttendance[]`, com hash SHA-256 de dedup |
| `src/lib/import/pipeline.ts` | Pipeline: grava em `technicians` e `raw_attendances` via Supabase JS |
| `src/lib/import/batch.ts` | Wrappers finos para as RPCs `fn_open_import_batch` / `fn_close_import_batch_success` / `fn_close_import_batch_error` |
| `src/routes/_authenticated/import.tsx` | Tela manual: lê XLSX no browser, monta `RawExcelRow[]`, chama a server function `importAttendances` |

## 2. Imports diretos

### `src/lib/import/adapters/connect.ts`
- Externo: nenhum.
- Interno: `../types` (`AdapterResult`, `NormalizedAttendance`).
- Web APIs usadas: `crypto.subtle.digest("SHA-256", …)`, `TextEncoder`, `console.warn`.
- Browser-only? **Não.** `crypto.subtle` e `TextEncoder` existem em Deno.
- Node-only? **Não.**
- TanStack? **Não.**
- SupabaseClient? **Não.**

### `src/lib/import/pipeline.ts`
- Externo: `type { SupabaseClient } from "@supabase/supabase-js"` (apenas type import).
- Interno: `./types`.
- Web APIs: `console.error`.
- Browser-only? **Não.**
- Node-only? **Não.**
- TanStack? **Não.**
- SupabaseClient? **Sim, como parâmetro.** Client já autenticado é injetado; o módulo é agnóstico à origem do cliente (server function ou Edge).

### `src/lib/import/batch.ts`
- Externo: `type { SupabaseClient } from "@supabase/supabase-js"`.
- Interno: `./types`.
- Web APIs: `console.warn`, `console.error`.
- Browser-only? **Não.**
- Node-only? **Não.**
- TanStack? **Não.**
- SupabaseClient? **Sim, como parâmetro.**

### `src/routes/_authenticated/import.tsx`
- Externo: `@tanstack/react-router`, `@tanstack/react-start`, `react`, `xlsx`, `@/integrations/supabase/client`, `@/components/*`, `@/lib/api/*`, `@/lib/permissions`, `@/hooks/*`.
- Web APIs usadas no fluxo de parse: `File.arrayBuffer()`, `XLSX.read`, `XLSX.utils.sheet_to_json`.
- Browser-only? **Sim (a tela inteira).** `File`, DOM, hooks React, `window.setInterval`, `window.addEventListener("beforeunload")`, `useNavigate`, JSX.
- **Trecho reutilizável (linhas 31–217):** `HEADER_MAP`, `normalizeHeader`, `buildHeaderIndex`, `excelSerialToDate`, `excelFractionToTime`, `cellToString`, e o laço que preenche `RawExcelRow[]`. Este trecho não depende de DOM/React — depende só de `xlsx`.

## 3. Compatibilidade Deno por dependência

| Dep | Onde | Deno? | Observação |
|---|---|---|---|
| `xlsx@0.18.5` | tela manual | **OK** | Baixado como `npm:xlsx@0.18.5`; parseia via `deno run`. Ver `F0-bundle-report.md`. |
| `@supabase/supabase-js@^2.107` | pipeline/batch (type import) | **OK** | Type-only nos módulos reutilizáveis. Em F3, a Edge Function usará `npm:@supabase/supabase-js` ou `esm.sh` com service_role. |
| `crypto.subtle` (Web Crypto) | adaptador Connect | **OK** | Disponível em Deno/Workers. |
| `TextEncoder` | adaptador Connect | **OK** | Web standard. |
| `@tanstack/react-router` | tela manual | **N/A** | Não usado pelos módulos reutilizáveis. Ficará apenas na tela. |
| `@tanstack/react-start` | tela manual + server functions | **N/A** | Server functions rodam no Worker do TanStack; a Edge Function é um alvo separado (Deno) e não importa TanStack. |
| `react` | tela manual | **Browser-only** | Não sai da tela. |
| `@/integrations/supabase/client` | tela manual | **Browser-only** | Cliente publishable. Não sai da tela. |
| `File`, `arrayBuffer()` | tela manual | **Browser-only** | Substituído na Edge por `bytes` do download Storage. |

## 4. Imports transitivos do parser (medido via `deno info`)

Fixture `parser_deno.ts` (parser + fixture sintética in-memory):

```
9 unique deps, 13.4 MB total
├── xlsx@0.18.5           7.15 MB
│   ├── adler-32@1.3.1    19.91 KB
│   ├── cfb@1.2.2         362.2 KB
│   ├── codepage@1.15.0   5.41 MB
│   ├── crc-32@1.2.2      30.32 KB
│   ├── ssf@0.11.2        95.44 KB
│   │   └── frac@1.1.2    11.81 KB
│   ├── wmf@1.0.2         310.82 KB
│   └── word@0.3.0        13.75 KB
```

Nenhum `.node`, `binding.gyp` ou `child_process`. Todos os pacotes são JS puro.

## 5. Uso de crypto e APIs sensíveis

- `crypto.subtle.digest("SHA-256", …)` — usado em `adapters/connect.ts` para gerar `attendance_hash`. Web Crypto é padrão em Deno; hash idêntico ao Node/browser.
- `TextEncoder` — padrão em Deno.
- Nenhum uso de `Buffer`, `fs`, `path`, `child_process`, `os`, `net`, `http` ou `stream` nos módulos reutilizáveis.

## 6. Conclusão de mapa

Os três módulos **`adapters/connect.ts`, `pipeline.ts` e `batch.ts` são
isomórficos** por construção: só dependem de tipos do Supabase JS e de
Web APIs padrão. Podem ser importados como estão a partir de código Deno,
desde que o chamador injete um `SupabaseClient` já autenticado.

A tela `import.tsx` **não é reutilizável**: mistura DOM, React, hooks e o
parser inline. Em F0 o parser foi extraído para
`src/lib/import/parse-connect-xlsx.ts` (rascunho **não integrado**). Em F3
(não autorizada), o import.tsx passará a chamar esse módulo e a Edge
Function usará o mesmo import.
