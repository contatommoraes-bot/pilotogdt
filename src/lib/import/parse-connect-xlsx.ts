/**
 * ============================================================
 * RASCUNHO NÃO INTEGRADO — Fase F0 (Plano Técnico v2)
 * ============================================================
 *
 * Este módulo extrai APENAS o estágio de leitura de XLSX + mapeamento de
 * cabeçalhos + geração de `RawExcelRow[]` que hoje vive inline em
 * `src/routes/_authenticated/import.tsx`. O objetivo é ter uma unidade
 * isomórfica (Node + Deno) que possa ser importada tanto pela tela manual
 * quanto por uma futura Edge Function `ingest-pcp` sem duplicar regra.
 *
 * F0 (autorizada agora):
 *   - Este arquivo NÃO é importado por `import.tsx`.
 *   - Este arquivo NÃO altera o comportamento observável do sistema.
 *   - Este arquivo NÃO é chamado por nenhuma server function.
 *
 * F3 (NÃO autorizada) integrará este módulo em `import.tsx` e no
 * rascunho da Edge Function `ingest-pcp`.
 *
 * Regras preservadas byte-a-byte de `import.tsx`:
 *   - `HEADER_MAP` idêntico (mesmos aliases, mesma ordem de campos).
 *   - `normalizeHeader` idêntica (lower + NFD strip + trim).
 *   - `excelSerialToDate` idêntica (base 25569, UTC).
 *   - `excelFractionToTime` idêntica.
 *   - `cellToString` idêntica (kind: date | time | text).
 *   - Descarte de linhas totalmente vazias idêntico.
 *   - Cálculo de cabeçalhos ausentes idêntico (os/wo/contrato/uf/tipo_os opcionais).
 *
 * Compatibilidade Deno:
 *   - Usa apenas `xlsx` (npm) — a mesma dep já usada pela tela.
 *   - Não usa `File`, `FileReader`, `window`, `document`, `localStorage`.
 *   - Aceita `ArrayBuffer | Uint8Array` como entrada; o chamador entrega o
 *     buffer bruto (browser: `await file.arrayBuffer()`; Deno: bytes do
 *     download via Storage service_role).
 *   - `TextEncoder`/`crypto.subtle` NÃO são usados aqui (o hash SHA-256
 *     acontece adiante, no adaptador Connect existente).
 */
import * as XLSX from "xlsx";
import type { RawExcelRow } from "@/lib/import/adapters/connect";

/**
 * Mapa idêntico ao usado em `import.tsx`. Mantido como constante exportada
 * para permitir teste de equivalência campo-a-campo.
 */
export const HEADER_MAP: Record<keyof RawExcelRow, string[]> = {
  data_cadastro: ["data cadastro", "data de cadastro", "datacadastro"],
  tecnico: ["técnico", "tecnico"],
  wo: ["wo", "work order", "ordem", "ordem de servico"],
  os: ["os", "ordem de serviço", "service order"],
  contrato: ["contrato", "contract", "numero contrato", "número do contrato"],
  cod: ["cod"],
  endereco: ["endereço", "endereco", "destino", "endereço destino"],
  numero: ["numero", "número", "nro"],
  complemento: ["complemento"],
  bairro: ["bairro"],
  cidade: ["cidade", "municipio", "localidade", "cidade destino", "município"],
  uf: ["uf", "estado"],
  cep: ["cep"],
  inicio: ["início", "inicio", "hora inicio", "start"],
  fim: ["fim", "hora fim", "end"],
  tipo_os: [
    "tipo os", "tipo de os", "tipo", "tipo servico",
    "tipo de serviço", "tipo de servico", "tipo_os",
  ],
};

/**
 * Campos considerados opcionais na detecção de cabeçalhos ausentes.
 * Espelha exatamente o filtro atual da tela.
 */
const OPTIONAL_HEADERS: ReadonlyArray<keyof RawExcelRow> = [
  "os",
  "wo",
  "contrato",
  "uf",
  "tipo_os",
];

function normalizeHeader(h: string): string {
  return h
    .toString()
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .trim();
}

function buildHeaderIndex(headers: string[]): Record<keyof RawExcelRow, number | null> {
  const normalized = headers.map(normalizeHeader);
  const out: Record<string, number | null> = {};
  for (const key of Object.keys(HEADER_MAP) as (keyof RawExcelRow)[]) {
    const aliases = HEADER_MAP[key].map(normalizeHeader);
    const idx = normalized.findIndex((h) => aliases.includes(h));
    out[key] = idx === -1 ? null : idx;
  }
  return out as Record<keyof RawExcelRow, number | null>;
}

function excelSerialToDate(serial: number): string {
  const ms = Math.round((serial - 25569) * 86400 * 1000);
  const d = new Date(ms);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, "0");
  const day = String(d.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function excelFractionToTime(fraction: number): string {
  const totalSec = Math.round(fraction * 86400);
  const h = Math.floor(totalSec / 3600);
  const m = Math.floor((totalSec % 3600) / 60);
  const s = totalSec % 60;
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

function cellToString(v: unknown, kind: "date" | "time" | "text"): string | null {
  if (v === null || v === undefined || v === "") return null;
  if (typeof v === "number") {
    if (kind === "date") return excelSerialToDate(v);
    if (kind === "time") {
      const frac = v - Math.floor(v);
      return excelFractionToTime(frac >= 0 ? frac : v);
    }
    return String(v);
  }
  return String(v).trim();
}

export type ParseConnectXlsxResult =
  | { ok: true; rows: RawExcelRow[]; sheetName: string; totalDataRows: number }
  | { ok: false; error: "empty_sheet" | "missing_headers"; missing?: string[] };

/**
 * Lê um arquivo XLSX do Connect e devolve `RawExcelRow[]`.
 *
 * O input aceita qualquer buffer binário — o chamador é responsável por
 * transportar os bytes até aqui (não abrimos File/FileReader neste módulo).
 */
export function parseConnectXlsx(
  input: ArrayBuffer | Uint8Array,
): ParseConnectXlsxResult {
  const wb = XLSX.read(input, { type: "array", cellDates: false });
  const sheetName = wb.SheetNames[0];
  const sheet = wb.Sheets[sheetName];
  const aoa = XLSX.utils.sheet_to_json<unknown[]>(sheet, {
    header: 1,
    raw: true,
    defval: null,
  });

  if (aoa.length < 2) {
    return { ok: false, error: "empty_sheet" };
  }

  const headers = (aoa[0] as unknown[]).map((h) => (h ?? "").toString());
  const idx = buildHeaderIndex(headers);

  const missing = (Object.keys(idx) as (keyof RawExcelRow)[]).filter(
    (k) => idx[k] === null && !OPTIONAL_HEADERS.includes(k),
  );
  if (missing.length > 0) {
    return { ok: false, error: "missing_headers", missing };
  }

  const rows: RawExcelRow[] = [];
  for (let i = 1; i < aoa.length; i++) {
    const r = aoa[i] as unknown[];
    if (!r || r.every((c) => c === null || c === "")) continue;
    rows.push({
      data_cadastro: cellToString(idx.data_cadastro != null ? r[idx.data_cadastro] : null, "date"),
      tecnico:      cellToString(idx.tecnico      != null ? r[idx.tecnico]      : null, "text"),
      wo:           cellToString(idx.wo           != null ? r[idx.wo]           : null, "text"),
      os:           cellToString(idx.os           != null ? r[idx.os]           : null, "text"),
      contrato:     cellToString(idx.contrato     != null ? r[idx.contrato]     : null, "text"),
      cod:          cellToString(idx.cod          != null ? r[idx.cod]          : null, "text"),
      endereco:     cellToString(idx.endereco     != null ? r[idx.endereco]     : null, "text"),
      numero:       cellToString(idx.numero       != null ? r[idx.numero]       : null, "text"),
      complemento:  cellToString(idx.complemento  != null ? r[idx.complemento]  : null, "text"),
      bairro:       cellToString(idx.bairro       != null ? r[idx.bairro]       : null, "text"),
      cidade:       cellToString(idx.cidade       != null ? r[idx.cidade]       : null, "text"),
      uf:           cellToString(idx.uf           != null ? r[idx.uf]           : null, "text"),
      cep:          cellToString(idx.cep          != null ? r[idx.cep]          : null, "text"),
      inicio:       cellToString(idx.inicio       != null ? r[idx.inicio]       : null, "time"),
      fim:          cellToString(idx.fim          != null ? r[idx.fim]          : null, "time"),
      tipo_os:      cellToString(idx.tipo_os      != null ? r[idx.tipo_os]      : null, "text"),
    });
  }

  return { ok: true, rows, sheetName, totalDataRows: aoa.length - 1 };
}
