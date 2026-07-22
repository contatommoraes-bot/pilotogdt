# F0.1-B — Equivalência do adaptador (`adaptConnectRows`) sobre saídas A/B

## Escopo

Estender a prova de F0.1 além do parser: alimentar o adaptador
`adaptConnectRows` (`src/lib/import/adapters/connect.ts`) com as duas
saídas `RawExcelRow[]` já provadas idênticas (A = oráculo `import.tsx`,
B = parser compartilhado `parse-connect-xlsx.ts`), e comparar os
`NormalizedAttendance[]` resultantes campo a campo, incluindo o
`attendance_hash` de deduplicação.

Nenhum acesso a banco, nenhuma chamada a `runImportPipeline`, nenhuma
gravação em `import_batches`, `technicians` ou `raw_attendances`.
Harness isolado sob `docs/implementation-reports/pcp-ingest-v1/harness-f01b/`.

## Fixture

- Fixture real sanitizada — a MESMA de F0.1.
- SHA-256: `97fdefba5239adfbdec2e2907bb877ef63af03d0c9b0ff084f735caa5ab42ae5`
- Tamanho: `82.608` bytes
- Uso: cópia transitória em `/tmp/f01b/fixture.xlsx`, apagada ao final.
- Não commitada, não incluída em ZIP, não enviada a projeto remoto,
  nunca logada em conteúdo individual de célula.

## Metodologia

1. Cópia local transitória.
2. Leitura única em Node/Bun (`fs.readFileSync`), passagem do mesmo
   `ArrayBuffer` para os dois parsers.
3. Aplicação de `adaptConnectRows` sobre cada uma das saídas.
4. Comparação estrutural:
   - contadores agregados (`totalRows`, `prepared`, `invalidCodDiscarded`,
     `invalidRowsDiscarded`, `warnings`);
   - iteração campo a campo em cada `NormalizedAttendance` produzido;
   - comparação posicional de `attendance_hash`;
   - checagem de warning textual de fallback de UF.
5. Registro de contagens não-nulas por campo (agregado, sem PII).

Runtime: Node 22.22.0 executado via Bun 1.3.3 (Bun resolve TS
nativamente; adaptador não recebeu qualquer transformação lógica).
Biblioteca XLSX: `xlsx@0.18.5`.

## Resultado

| Métrica | Valor |
|---|---|
| `RawExcelRow` (A/B) | 352 / 352 |
| Comparações campo a campo (parser, reconfirmação) | 5.632 |
| Divergências no parser (reconfirmação) | **0** |
| `AdapterResult.totalRows` (A/B) | 352 / 352 |
| `AdapterResult.prepared.length` (A/B) | 20 / 20 |
| `invalidCodDiscarded` (A/B) | 332 / 332 |
| `invalidRowsDiscarded` (A/B) | 0 / 0 |
| `warnings.length` (A/B) | 1 / 1 |
| Warning UF (A/B) | `"UF ausente em 20 linha(s): usando PA como padrão."` (idêntico) |
| Comparações campo a campo (adaptador) | 480 (20 linhas × 24 campos) |
| Divergências no adaptador | **0** |
| Divergências em `attendance_hash` | **0** |
| Classificação | **EQUIVALENTE** |

Notas operacionais (não são divergências entre A e B; apenas evidências
agregadas de que o adaptador funcionou como esperado sobre a fixture):

- 332 das 352 linhas foram descartadas por `INVALID_COD_VALUES`
  (esperado — a fixture contém majoritariamente `COD` inválido).
- 20 linhas atravessaram o adaptador; nas 20, o fallback de UF para `PA`
  foi acionado e o split `numero-bairro` foi aplicado.
- `complemento` é o único campo opcional realmente esparso (8 de 20).
- `tipo_os_raw` normalizado veio populado em 15 de 20 linhas.

### Contagens não-nulas por campo em `NormalizedAttendance` (A ≡ B)

| Campo | Não-nulos |
|---|---:|
| registration_date | 20 |
| technician_name_original | 20 |
| normalized_technician | 20 |
| work_order | 20 |
| service_order | 20 |
| contract_number | 20 |
| cod | 20 |
| destination_address | 20 |
| normalized_address | 20 |
| numero | 20 |
| complemento | 8 |
| bairro | 20 |
| cidade | 20 |
| uf | 20 |
| cep | 20 |
| start_time | 20 |
| end_time | 20 |
| attendance_hash | 20 |
| street_name | 20 |
| number_raw | 20 |
| house_number | 20 |
| neighborhood | 20 |
| full_geocode_address | 20 |
| tipo_os_raw | 15 |

## Type-check e build (comandos reais)

Ambos executados na raiz do projeto, sem modificação de arquivos de
produção, após a prova.

### `bunx tsgo --noEmit`

- Exit code: **2**
- Duração real: **2,871 s**
- 12 diagnósticos, TODOS pré-existentes e não relacionados a F0.1-B.
  Padrão único: `Property 'search' is missing` em `{ to: "/auth" }`
  (mudança de contrato do TanStack Router: rota `/auth` passou a exigir
  `search`). Arquivos afetados:
  `src/components/{AppSidebar,GlobalNavigation,ProfileGate}.tsx`,
  `src/pages/{DowntimeCodes,OperationalAreas,ServiceGroups}.tsx`,
  `src/routes/_authenticated/{import,route}.tsx`, `src/routes/index.tsx`,
  `src/routes/set-password.tsx`.
- Nenhum diagnóstico aponta para `harness-f01b/`,
  `parse-connect-xlsx.ts` ou `adapters/connect.ts`.

### `bun run build`

- Exit code: **0**
- Duração real: **33,393 s**
- Saída final: `✓ built in 14.97s` + `nitro` gera `dist/server/wrangler.json`,
  `.wrangler/deploy/config.json`, `dist/client/_headers`, `dist/nitro.json`.
- Sem erros; sem warnings de compilação relacionados ao harness ou aos
  módulos exercitados.

O build **passa** apesar dos diagnósticos de tsgo — os erros são de
contratos de rota que o build de produção tolera. Este relatório NÃO
propõe corrigi-los (fora do escopo autorizado).

## Ambiente

| Item | Versão |
|---|---|
| Node.js | v22.22.0 |
| Bun | 1.3.3 |
| `xlsx` | 0.18.5 |

## Higienização pós-execução

- `/tmp/f01b/fixture.xlsx` removido ao final.
- Nenhum valor individual da fixture aparece neste relatório, em logs,
  em ZIPs, ou em qualquer arquivo commitado.
- Harness preservado sob `docs/implementation-reports/pcp-ingest-v1/harness-f01b/`
  para reprodutibilidade (não é importado pelo runtime de produção).
- Saída agregada persistida em `harness-f01b/result.aggregate.json`
  (apenas contadores e hashes de atendimento; sem PII).

## Conclusão

**F0.1-B: EQUIVALENTE.**

- Parser oráculo `import.tsx` ≡ parser compartilhado
  `parse-connect-xlsx.ts` (5.632 comparações, 0 divergências).
- `adaptConnectRows` sobre saída A ≡ `adaptConnectRows` sobre saída B
  (480 comparações campo a campo, 0 divergências; 20/20 hashes idênticos;
  contadores e warnings idênticos).

Combinado com F0 (Node ≡ Deno sobre fixture sintética) e F0.1
(parser oráculo ≡ compartilhado sobre fixture real), a equivalência
funcional do pipeline até `NormalizedAttendance[]` (inclusive
`attendance_hash`) fica formalmente estabelecida para a fixture real
sanitizada.

## Escopo negativo

- F0.2 e F1 permanecem **não autorizadas**.
- Nenhuma alteração em `import.tsx`, `parse-connect-xlsx.ts`,
  `adapters/connect.ts`, `pipeline.ts`, banco, bucket, robô, Edge
  Functions ou secrets.
- Integração de `parse-connect-xlsx.ts` em `import.tsx` continua
  pertencendo a F3 e não é objeto desta fatia.
