# F0.1 — Equivalência do parser (import.tsx × parse-connect-xlsx.ts) com fixture REAL sanitizada

## Escopo

Comparar, sobre o **mesmo** arquivo XLSX real sanitizado do Connect, a
saída de **dois** parsers:

- **A — Oráculo:** lógica atualmente em produção em
  `src/routes/_authenticated/import.tsx` (linhas 31-99 e 172-217),
  transplantada VERBATIM para um módulo executável em Node
  (`/tmp/f01/parser_from_import_tsx.mjs`, transitório). Nenhuma alteração
  lógica: mesmas constantes `HEADER_MAP`, mesmas funções
  `normalizeHeader`, `buildHeaderIndex`, `excelSerialToDate`,
  `excelFractionToTime`, `cellToString` e o mesmo laço de preenchimento
  de `RawExcelRow`.
- **B — Novo parser compartilhado:** `src/lib/import/parse-connect-xlsx.ts`
  (já validado em F0 quanto à equivalência Node × Deno).

Ambos consumiram os **mesmos bytes** do arquivo, lidos uma única vez do
disco e passados como `ArrayBuffer` idêntico para `XLSX.read`.

Isto fecha o **Cenário A** que ficou pendente ao final de F0.

## Fixture

- Origem: exportação real do Connect, sanitizada localmente pelo
  responsável antes do envio.
- Identificação (única forma permitida):
  - SHA-256: `97fdefba5239adfbdec2e2907bb877ef63af03d0c9b0ff084f735caa5ab42ae5`
  - Tamanho: `82.608` bytes
- **Tratamento:** transitória. Copiada apenas para `/tmp/f01/` durante a
  execução e apagada ao final desta prova. **Não** foi commitada, **não**
  entrou em nenhum ZIP, **não** foi enviada a nenhum projeto remoto,
  **não** foi registrada em logs — nem seu conteúdo nem qualquer campo
  de célula individualizado. Este relatório contém apenas o hash, o
  tamanho em bytes e **contagens agregadas por coluna**.

## Metodologia

1. Cópia local transitória da fixture para `/tmp/f01/fixture.xlsx`.
2. Leitura única dos bytes em Node 22 (`fs.readFileSync`).
3. Passagem do mesmo `ArrayBuffer` para os dois parsers.
4. Comparação estrita:
   - contagem de linhas produzidas,
   - `sheetName` e `totalDataRows`,
   - iteração campo a campo em cada uma das 352 linhas × 16 campos
     (5.632 comparações), com `!==` estrito.
5. Registro de contagens não-nulas por campo (agregado, sem valores).

Runtime: Node 22 via `bun run` (o Bun apenas resolve TypeScript;
o parser B foi executado sem transformações lógicas).
Biblioteca XLSX: `xlsx@0.18.5` (a mesma versão consumida por `import.tsx`).

## Resultado

| Métrica | A (import.tsx) | B (parse-connect-xlsx.ts) |
|---|---|---|
| `ok` | `true` | `true` |
| `sheetName` | `Sheet1` | `Sheet1` |
| `totalDataRows` | 353 | 353 |
| Linhas produzidas | 352 | 352 |
| Comparações campo a campo | — | 5.632 |
| **Diferenças detectadas** | — | **0** |
| `equal` | — | **true** |

A linha excedente (`totalDataRows=353` vs `rows=352`) corresponde a uma
linha totalmente vazia, descartada por ambos os parsers pela mesma
regra (`r.every((c) => c === null || c === "")`).

### Contagens não-nulas por campo (idênticas em A e B)

| Campo | Não-nulos |
|---|---:|
| data_cadastro | 352 |
| tecnico | 351 |
| wo | 352 |
| os | 352 |
| contrato | 352 |
| cod | 22 |
| endereco | 352 |
| numero | 352 |
| complemento | 215 |
| bairro | 352 |
| cidade | 352 |
| uf | 0 |
| cep | 352 |
| inicio | 352 |
| fim | 352 |
| tipo_os | 254 |

Observações operacionais (não são divergências entre A e B):

- `uf` vem 100% vazio no arquivo — o fallback é responsabilidade do
  adaptador Connect (`src/lib/import/adapters/connect.ts`), fora do
  escopo deste parser.
- `cod` aparece populado em apenas 22 linhas; as demais chegam vazias
  ao parser. O descarte de `COD` inválido também é responsabilidade do
  adaptador.
- `tipo_os` vem populado em 254 de 352 linhas.
- `tecnico` tem 1 linha com valor ausente.

Esses comportamentos são **idênticos** nos dois parsers.

## Conclusão

Para a fixture real sanitizada (SHA-256 acima), o parser compartilhado
`src/lib/import/parse-connect-xlsx.ts` produz `RawExcelRow[]` **idêntico
campo a campo** à lógica atualmente em produção em
`src/routes/_authenticated/import.tsx`. Zero divergências em 5.632
comparações.

Combinado com o resultado de F0 (equivalência Node × Deno sobre fixture
sintética, bytes idênticos), a equivalência total do parser
compartilhado fica formalmente estabelecida:

> **Cenário A — parser compartilhado ≡ importador manual atual: PROVADO.**
> **Cenário B — parser compartilhado em Node ≡ em Deno: PROVADO (F0).**

## Higienização pós-execução

- `/tmp/f01/fixture.xlsx` removido ao final da execução.
- Nenhum campo individual da fixture aparece neste relatório, no
  console, em qualquer ZIP, ou em qualquer arquivo commitado.
- Nenhum upload para projeto remoto foi realizado.

## Escopo negativo

- F0.2 e F1 **permanecem não autorizadas**.
- Nenhuma alteração foi feita em `src/routes/_authenticated/import.tsx`,
  em `src/lib/import/parse-connect-xlsx.ts`, no banco, no bucket, no
  robô, em Edge Functions ou em secrets.
- A integração do parser compartilhado em `import.tsx` continua
  pertencendo a F3 e não é objeto desta fatia.
