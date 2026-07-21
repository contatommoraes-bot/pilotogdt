# F0 — Equivalência do parser (Node × Deno)

## Escopo real desta prova — leia primeiro

**O que foi comparado:** cenário **B** — o **novo** parser
(`parse-connect-xlsx.ts`), extraído a partir da lógica de `import.tsx`,
executado em **Node 22** contra o **mesmo** parser executado em
**Deno 2.6**, ambos consumindo os mesmos bytes de uma fixture sintética
in-memory.

**O que NÃO foi comparado (cenário A ainda pendente):** a lógica atual
efetivamente em uso em `src/routes/_authenticated/import.tsx` **não** foi
executada como oráculo. Não houve diff entre "saída do importador
manual atual em produção" e "saída do novo parser". A extração do
parser é textual/estrutural (mesmas funções `HEADER_MAP`,
`normalizeHeader`, `buildHeaderIndex`, `excelSerialToDate`,
`excelFractionToTime`, `cellToString` e o laço de preenchimento foram
transplantados sem modificação lógica), mas isso **não substitui** um
teste ponta a ponta contra a rota atual com fixture real.

**Classificação formal desta prova:**

> Equivalência entre runtimes comprovada; equivalência com o importador
> manual atual ainda pendente.

**F0.1 requerida** (subfatia opcional a autorizar) — executar um novo
harness que:

1. Carregue uma fixture **real do Connect**, sanitizada localmente
   (sem PII, sem contratos reais, sem WO/OS reais), transitória, jamais
   commitada nem logada, identificada apenas por hash.
2. Rode a lógica atual de `import.tsx` (extraindo o handler para um
   entrypoint testável em Node) e o novo `parse-connect-xlsx.ts`.
3. Compare `RawExcelRow[]` campo a campo entre os dois.
4. Só então o cenário A ficará provado.

Até F0.1 concluída, a equivalência com o importador manual atual é
**assumida** com base em transplante textual do código, **não provada**.

---

Objetivo declarado desta prova (cenário B): provar que o parser
compartilhado (`parse-connect-xlsx.ts`) produz `RawExcelRow[]` idêntico,
campo a campo, quando executado sob duas plataformas: **Node 22**
(equivalente à runtime do TanStack Worker) e **Deno 2.6** (equivalente à
runtime da Supabase Edge Function).


## Fixture

**Nenhuma fixture real do Connect foi utilizada.** Uma fixture
XLSX sintética foi construída **in-memory** pelo próprio harness, sem
gravação em disco, contendo apenas dados fictícios (`TESTE ALFA`,
`TESTE BETA`, `TESTE GAMA`, endereços genéricos, sem CPF, sem contrato
real, sem ordem de serviço real). Isso satisfaz a restrição:

> "A fixture real ou sanitizada não deve ser commitada se possuir nomes,
> endereços, contratos, logins ou outros dados pessoais; deve ser usada
> apenas de forma local/transitória; não deve aparecer no ZIP documental;
> não deve aparecer em logs; não deve ser enviada para repositório público."

A fixture cobre:
- data BR (`01/12/2025`),
- data ISO (`2025-12-01`),
- data como serial Excel (`45992`),
- horário como string (`08:00`, `09:30`),
- horário como fração Excel (`0.375`, `0.4375`),
- linha totalmente vazia (descarte esperado),
- `COD` inválido (`0 - CONTRATO DESATRIBUÍDO`) — o parser ainda entrega a
  linha; o descarte é responsabilidade do adaptador Connect (fora do
  escopo deste teste),
- UF vazia (fallback é responsabilidade do adaptador),
- número no formato `100-CENTRO` (split é responsabilidade do adaptador).

**Fixture real do Connect não estava acessível de forma segura neste
sandbox. Sem inventar dados: uma execução com fixture real do Connect é
recomendada em F0.1 (subfatia opcional a autorizar), usando um arquivo
sanitizado local, transitório, jamais commitado ou logado, com
identificação apenas por linha (não por conteúdo).**

## Metodologia

1. Harness A (`/tmp/f0-bundle/parser_node.cjs`) — CommonJS, Node 22,
   `require("xlsx")` do `node_modules` da árvore atual.
2. Harness B (`/tmp/f0-bundle/parser_deno.ts`) — TypeScript, Deno 2.6,
   `import * as XLSX from "npm:xlsx@0.18.5"`.
3. Ambos constroem a MESMA fixture in-memory com o mesmo `xlsx.aoa_to_sheet`
   / `xlsx.write` (garantindo bytes idênticos).
4. Cada harness lê os bytes, chama a mesma lógica de parse
   (`HEADER_MAP`, `normalizeHeader`, `buildHeaderIndex`,
   `excelSerialToDate`, `excelFractionToTime`, `cellToString`, laço de
   preenchimento) e imprime o `RawExcelRow[]` em JSON.
5. Comparação estrita via `==` em Python sobre os JSON decodificados.

## Resultado

| Métrica | Node 22 | Deno 2.6 |
|---|---|---|
| `ok` | true | true |
| Linhas produzidas | 3 | 3 |
| Bytes da fixture (xlsx.write) | 18512 | 18512 |
| `rows` equal (field-by-field, ordered) | **True** | — |

Saída do comparador:

```
node ok: True rows: 3
deno ok: True rows: 3
rows equal: True
bytes equal: True | node: 18512 deno: 18512
```

## Amostra do output (fictícia)

```json
[
  {
    "data_cadastro": "01/12/2025",
    "tecnico": "TESTE ALFA",
    "wo": "W1", "os": "O1", "contrato": "C1", "cod": "1234",
    "endereco": "RUA UM", "numero": "100-CENTRO",
    "complemento": "APT 1", "bairro": null,
    "cidade": "BELÉM", "uf": "PA", "cep": "66000-000",
    "inicio": "08:00", "fim": "09:30", "tipo_os": "INSTALACAO"
  },
  {
    "data_cadastro": "2025-12-01",
    "tecnico": "TESTE BETA",
    "wo": "W2", "os": "O2", "contrato": "C2",
    "cod": "0 - CONTRATO DESATRIBUÍDO",
    "endereco": "RUA DOIS", "numero": "200",
    "complemento": null, "bairro": "BOA VISTA",
    "cidade": "BELÉM", "uf": "PA", "cep": null,
    "inicio": "09:00", "fim": "10:00", "tipo_os": null
  },
  {
    "data_cadastro": "2025-12-01",
    "tecnico": "TESTE GAMA",
    "wo": "W3", "os": "O3", "contrato": "C3", "cod": "9999",
    "endereco": "RUA TRÊS", "numero": "300",
    "complemento": null, "bairro": "SÃO BRÁS",
    "cidade": "BELÉM", "uf": null, "cep": null,
    "inicio": "09:00:00", "fim": "10:30:00", "tipo_os": "REPARO"
  }
]
```

Observações:
- A `data_cadastro` da 1ª linha é preservada no formato BR (`01/12/2025`)
  porque o parser NÃO faz conversão para ISO nessa etapa — essa
  responsabilidade é do adaptador Connect (`parseDate` em
  `adapters/connect.ts`, que já reconhece BR/ISO/serial).
- A 3ª linha (`serial=45992`) foi convertida para `2025-12-01` porque o
  parser trata número como data quando o campo é declarado como `date` em
  `cellToString(..., "date")`.
- `inicio`/`fim` da 3ª linha vieram como fração e foram convertidos para
  `HH:MM:SS`.
- A linha totalmente vazia foi descartada (esperado).

## Ressalvas

1. Fixture sintética não cobre:
   - Cabeçalhos com espaços exóticos ou emojis;
   - Layouts multi-planilha (o parser lê apenas `SheetNames[0]`, igual à
     tela);
   - XLSX gravado por Excel/LibreOffice em vez de `xlsx.write` do próprio
     lib.
2. Antes de F3, é recomendável repetir este teste com uma fixture real
   do Connect **sanitizada**, apenas local/transitória, para confirmar
   equivalência em cenários de headers com acentos e serial Excel de
   datas emitidas pelo Connect.

## Conclusão

Para a fixture sintética coberta, **Node e Deno produzem
`RawExcelRow[]` idêntico byte a byte, com bytes de arquivo XLSX
idênticos** (cenário B). O parser é seguro para ser compartilhado entre
runtimes sem risco de divergência derivada da plataforma.

**A equivalência com o importador manual atual (`import.tsx`) permanece
não provada**; ver "Escopo real desta prova" no topo deste documento e
a subfatia F0.1 pendente.

