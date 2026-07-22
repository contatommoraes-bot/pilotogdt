# F0.1 — Source map do parser em `src/routes/_authenticated/import.tsx`

Documento de referência para a prova de equivalência F0.1. Enumera
literalmente as linhas e opções da lógica de leitura do XLSX até a
produção de `RawExcelRow[]` que serve de entrada para
`adaptConnectRows`. Nenhuma linha de produção foi alterada.

Arquivo inspecionado: `src/routes/_authenticated/import.tsx`
SHA-256: `10b661c4b93e3ce818b5ff19e60cc25819de1ead3bd095fd6076d4d5f23c5317`

## Constantes e utilitários (linhas 31-99)

| Trecho | Linhas | Responsabilidade |
|---|---|---|
| `HEADER_MAP` | 31-48 | Mapeamento canônico chave→aliases de cabeçalho. Ordem dos campos e listas de aliases idênticas em `parse-connect-xlsx.ts::HEADER_MAP`. |
| `normalizeHeader(h)` | 50-57 | `toString().toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim()`. Sem `upper`, sem colapso de espaços. |
| `buildHeaderIndex(headers)` | 59-68 | Para cada chave, primeiro alias normalizado que bate com o header normalizado. Nenhuma correspondência ⇒ `null`. |
| `excelSerialToDate(serial)` | 70-78 | `Math.round((serial - 25569) * 86400 * 1000)`; `UTC*` para compor `YYYY-MM-DD`. Base 25569 = 1970-01-01 em serial Excel. |
| `excelFractionToTime(fraction)` | 80-86 | `Math.round(fraction * 86400)` ⇒ HH:MM:SS zero-padded. |
| `cellToString(v, kind)` | 88-99 | `null`/`undefined`/`""` ⇒ `null`. `number` + `kind==="date"` ⇒ `excelSerialToDate`. `number` + `kind==="time"` ⇒ `excelFractionToTime(v - Math.floor(v))` (com fallback `v` se negativo). `number` + `kind==="text"` ⇒ `String(v)`. Demais ⇒ `String(v).trim()`. |

## Pipeline de leitura (linhas 171-217)

| Etapa | Linha(s) | Chamada / opção exata |
|---|---|---|
| Materialização dos bytes | 171 | `const buf = await file.arrayBuffer();` |
| Leitura do workbook | 172 | `XLSX.read(buf, { type: "array", cellDates: false })`. `cellDates:false` mantém datas e horários como serial numérico — o parser NÃO delega parsing à `xlsx`. |
| Seleção da worksheet | 173-174 | `wb.SheetNames[0]` (primeira sheet), depois `wb.Sheets[sheetName]`. Nenhum filtro por nome. |
| Array of arrays | 175 | `XLSX.utils.sheet_to_json<unknown[]>(sheet, { header: 1, raw: true, defval: null })`. `header:1` produz AoA; `raw:true` desabilita formatação; `defval:null` preenche células vazias com `null`. |
| Guarda de vazio | 177-181 | `aoa.length < 2` ⇒ `"Planilha vazia ou sem dados."`. |
| Cabeçalhos | 183 | `(aoa[0] as unknown[]).map((h) => (h ?? "").toString())`. |
| Índice por chave | 184 | `buildHeaderIndex(headers)`. |
| Campos ausentes obrigatórios | 186-193 | Filtra chaves com `idx===null` **exceto** as opcionais: `os`, `wo`, `contrato`, `uf`, `tipo_os`. |
| Descarte de linha vazia | 197-198 | `if (!r \|\| r.every((c) => c === null \|\| c === "")) continue;` |
| Preenchimento de `RawExcelRow` | 199-216 | Um `cellToString` por campo, com o `kind` correto (`date` para `data_cadastro`; `time` para `inicio`/`fim`; `text` para todos os demais, inclusive `numero`, `cep`, `cod`). O índice do campo é acessado apenas quando `idx[key] != null`, caso contrário passa `null` a `cellToString`. |
| Entrada em `adaptConnectRows` | 219 (via `importFn`) | O array `rows: RawExcelRow[]` é embarcado na server function `importAttendances`; a função server chama `adaptConnectRows` antes de qualquer gravação. |

Nenhum outro caminho no arquivo atinge `RawExcelRow`. A tela não
compõe, mescla ou reordena as linhas — só descarta as totalmente
vazias e delega o resto ao adaptador.

## Correspondência com o parser compartilhado

Cada item da tabela acima tem contraparte byte-a-byte em
`src/lib/import/parse-connect-xlsx.ts`:

| Aspecto | `import.tsx` | `parse-connect-xlsx.ts` |
|---|---|---|
| `HEADER_MAP` | linhas 31-48 | linhas 45-65 |
| `normalizeHeader` | 50-57 | 79-86 |
| `buildHeaderIndex` | 59-68 | 88-97 |
| `excelSerialToDate` | 70-78 | 99-106 |
| `excelFractionToTime` | 80-86 | 108-114 |
| `cellToString` | 88-99 | 116-127 |
| `XLSX.read(..., { type: "array", cellDates: false })` | 172 | 142 |
| `sheet_to_json({ header:1, raw:true, defval:null })` | 175 | 145-149 |
| Cabeçalhos + índice | 183-184 | 155-156 |
| Filtro de opcionais `os/wo/contrato/uf/tipo_os` | 187 | 158-160 (`OPTIONAL_HEADERS`) |
| Descarte de linha vazia | 197-198 | 167-168 |
| Preenchimento `RawExcelRow` | 199-216 | 169-186 |

A prova de equivalência com fixture real
(`F0-1-parser-equivalence-real-fixture.md`) confirmou 5.632 comparações
estritas com 0 divergências.

## Escopo negativo

Este documento é puramente descritivo. Nenhum arquivo de produção foi
alterado. O parser compartilhado NÃO está integrado a `import.tsx`
(integração pertence a F3 e permanece não autorizada).
