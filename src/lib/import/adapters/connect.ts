import type { AdapterResult, NormalizedAttendance } from "../types";

/**
 * Linha bruta vinda do Excel do Connect/TOA, já com os campos mapeados
 * pelos cabeçalhos esperados. Este é o formato de entrada do adaptador
 * Connect — não deve ser usado como formato interno pelo pipeline.
 */
export type RawExcelRow = {
  data_cadastro: string | null;
  tecnico: string | null;
  wo: string | null;
  os: string | null;
  contrato: string | null;
  cod: string | null;
  endereco: string | null;
  numero: string | null;
  complemento: string | null;
  bairro: string | null;
  cidade: string | null;
  uf: string | null;
  cep: string | null;
  inicio: string | null;
  fim: string | null;
  /** Opcional: Tipo OS bruto vindo do Connect. Se ausente, permanece NULL. */
  tipo_os?: string | null;
};

const INVALID_COD_VALUES = new Set([
  "",
  "-",
  "0 - CONTRATO DESATRIBUÍDO",
  "0 - CONTRATO DESATRIBUIDO",
]);

/** Normaliza texto: remove acentos, colapsa espaços, trim + upper. */
function normalizeText(value: string | null | undefined): string {
  if (!value) return "";
  return value
    .toString()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/\s+/g, " ")
    .trim()
    .toUpperCase();
}

function sanitizeEmpty(value: string | null | undefined): string | null {
  if (value === null || value === undefined) return null;
  const s = value.toString().trim().toUpperCase();
  if (s === "" || s === "-" || s === "N/A" || s === "NA") return null;
  return value.toString().trim();
}

function parseDate(v: string | null): string | null {
  if (!v) return null;
  const s = v.toString().trim();
  if (!s) return null;
  const br = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  if (br) {
    const [, d, m, y] = br;
    return `${y}-${m.padStart(2, "0")}-${d.padStart(2, "0")}`;
  }
  const iso = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
  if (iso) {
    const [, y, m, d] = iso;
    return `${y}-${m.padStart(2, "0")}-${d.padStart(2, "0")}`;
  }
  const dt = new Date(s);
  if (!isNaN(dt.getTime())) {
    const y = dt.getFullYear();
    const m = String(dt.getMonth() + 1).padStart(2, "0");
    const d = String(dt.getDate()).padStart(2, "0");
    return `${y}-${m}-${d}`;
  }
  return null;
}

function parseTime(v: string | null): string | null {
  if (v === null || v === undefined) return null;
  const s = v.toString().trim();
  if (!s) return null;
  const m = s.match(/^(\d{1,2}):(\d{2})(?::(\d{2}))?$/);
  if (!m) return null;
  const [, h, mi, se] = m;
  return `${h.padStart(2, "0")}:${mi}:${se ?? "00"}`;
}

async function sha256Hex(input: string): Promise<string> {
  const buf = new TextEncoder().encode(input);
  const digest = await crypto.subtle.digest("SHA-256", buf);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/**
 * Adaptador Connect: recebe linhas brutas do Excel do Connect e retorna
 * `NormalizedAttendance[]` no formato interno do pipeline, além dos
 * contadores de descarte e warnings gerados pela normalização.
 *
 * Mantém byte-a-byte a lógica original de:
 *  - COD inválido;
 *  - parse de datas / horários;
 *  - split de `numero` em porta + bairro;
 *  - fallback de UF (PA) com warning;
 *  - hash de deduplicação (não altere sem migração de dados).
 */
export async function adaptConnectRows(rows: RawExcelRow[]): Promise<AdapterResult> {
  const result: AdapterResult = {
    totalRows: rows.length,
    prepared: [],
    invalidCodDiscarded: 0,
    invalidRowsDiscarded: 0,
    warnings: [],
  };

  let ufFallbackCount = 0;

  for (const r of rows) {
    const codRaw = (r.cod ?? "").toString().trim();
    if (INVALID_COD_VALUES.has(codRaw.toUpperCase())) {
      result.invalidCodDiscarded++;
      continue;
    }

    const tech = (r.tecnico ?? "").toString().trim();
    const addr = (r.endereco ?? "").toString().trim();
    const regDate = parseDate(r.data_cadastro);

    if (!tech || !addr || !regDate || !codRaw) {
      result.invalidRowsDiscarded++;
      continue;
    }

    const wo = sanitizeEmpty(r.wo);
    const os = (r.os ?? "").toString().trim();
    const contract = sanitizeEmpty(r.contrato);
    const start = parseTime(r.inicio);
    const end = parseTime(r.fim);

    const rawNum = r.numero?.toString().trim() || "";

    let numeroPorta = "";
    let bairroExtraido = "";
    if (rawNum.includes("-")) {
      const parts = rawNum.split("-");
      numeroPorta = parts[0].trim();
      bairroExtraido = parts.slice(1).join("-").trim();
    } else {
      numeroPorta = rawNum;
    }

    const complemento = r.complemento?.toString().trim() || null;
    const bairroOriginal = r.bairro?.toString().trim() || null;
    const bairro = (bairroExtraido || bairroOriginal) || null;
    const cidade = r.cidade?.toString().trim() || null;

    let uf = r.uf?.toString().trim();
    if (!uf) {
      uf = "PA";
      ufFallbackCount++;
    }

    const cep = r.cep?.toString().trim() || null;

    if (!cidade) {
      console.warn(`[Import] Linha sem cidade detectada para técnico ${tech} em ${regDate}`);
    }

    const fullAddrParts = [addr, numeroPorta, complemento, bairro, cidade, uf, "BRASIL"].filter(Boolean);
    const fullAddr = fullAddrParts.join(", ");
    const fullAddrWithCep = cep ? `${fullAddr}, ${cep}` : fullAddr;

    const hashSource = [
      regDate,
      normalizeText(tech),
      normalizeText(contract),
      normalizeText(wo),
      normalizeText(os),
      normalizeText(fullAddrWithCep),
      start ?? "00:00:00",
      end ?? "00:00:00",
    ].join("|");
    const attendance_hash = await sha256Hex(hashSource);

    const prepared: NormalizedAttendance = {
      registration_date: regDate,
      technician_name_original: tech,
      normalized_technician: normalizeText(tech),
      work_order: wo,
      service_order: os,
      contract_number: contract,
      cod: codRaw,
      destination_address: fullAddrWithCep,
      normalized_address: normalizeText(fullAddrWithCep),
      numero: numeroPorta,
      complemento,
      bairro,
      cidade,
      uf,
      cep,
      start_time: start,
      end_time: end,
      attendance_hash,
      street_name: addr,
      number_raw: rawNum,
      house_number: numeroPorta,
      neighborhood: bairro,
      full_geocode_address: fullAddrWithCep,
      tipo_os_raw: (() => {
        const t = normalizeText(r.tipo_os ?? null);
        return t === "" ? null : t;
      })(),
    };

    result.prepared.push(prepared);
  }

  if (ufFallbackCount > 0) {
    result.warnings.push(`UF ausente em ${ufFallbackCount} linha(s): usando PA como padrão.`);
  }

  return result;
}
