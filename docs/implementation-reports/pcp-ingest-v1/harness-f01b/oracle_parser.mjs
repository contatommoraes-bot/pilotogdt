// F0.1-B — Oráculo do parser: réplica VERBATIM da lógica de
// src/routes/_authenticated/import.tsx (linhas 31-99 e 172-217).
// Uso: importado por run_harness.mjs. Não faz I/O de disco nem rede.
// Não é importado pelo runtime de produção.
import * as XLSX from "xlsx";

export const HEADER_MAP = {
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
  tipo_os: ["tipo os", "tipo de os", "tipo", "tipo servico", "tipo de serviço", "tipo de servico", "tipo_os"],
};

function normalizeHeader(h) {
  return h.toString().toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim();
}

function buildHeaderIndex(headers) {
  const normalized = headers.map(normalizeHeader);
  const out = {};
  for (const key of Object.keys(HEADER_MAP)) {
    const aliases = HEADER_MAP[key].map(normalizeHeader);
    const idx = normalized.findIndex((h) => aliases.includes(h));
    out[key] = idx === -1 ? null : idx;
  }
  return out;
}

function excelSerialToDate(serial) {
  const ms = Math.round((serial - 25569) * 86400 * 1000);
  const d = new Date(ms);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, "0");
  const day = String(d.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function excelFractionToTime(fraction) {
  const totalSec = Math.round(fraction * 86400);
  const h = Math.floor(totalSec / 3600);
  const m = Math.floor((totalSec % 3600) / 60);
  const s = totalSec % 60;
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

function cellToString(v, kind) {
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

export function parseOracle(input) {
  const wb = XLSX.read(input, { type: "array", cellDates: false });
  const sheetName = wb.SheetNames[0];
  const sheet = wb.Sheets[sheetName];
  const aoa = XLSX.utils.sheet_to_json(sheet, { header: 1, raw: true, defval: null });
  if (aoa.length < 2) return { ok: false, error: "empty_sheet" };
  const headers = aoa[0].map((h) => (h ?? "").toString());
  const idx = buildHeaderIndex(headers);
  const missing = Object.keys(idx).filter(
    (k) => idx[k] === null && k !== "os" && k !== "wo" && k !== "contrato" && k !== "uf" && k !== "tipo_os",
  );
  if (missing.length > 0) return { ok: false, error: "missing_headers", missing };
  const rows = [];
  for (let i = 1; i < aoa.length; i++) {
    const r = aoa[i];
    if (!r || r.every((c) => c === null || c === "")) continue;
    rows.push({
      data_cadastro: cellToString(idx.data_cadastro != null ? r[idx.data_cadastro] : null, "date"),
      tecnico: cellToString(idx.tecnico != null ? r[idx.tecnico] : null, "text"),
      wo: cellToString(idx.wo != null ? r[idx.wo] : null, "text"),
      os: cellToString(idx.os != null ? r[idx.os] : null, "text"),
      contrato: cellToString(idx.contrato != null ? r[idx.contrato] : null, "text"),
      cod: cellToString(idx.cod != null ? r[idx.cod] : null, "text"),
      endereco: cellToString(idx.endereco != null ? r[idx.endereco] : null, "text"),
      numero: cellToString(idx.numero != null ? r[idx.numero] : null, "text"),
      complemento: cellToString(idx.complemento != null ? r[idx.complemento] : null, "text"),
      bairro: cellToString(idx.bairro != null ? r[idx.bairro] : null, "text"),
      cidade: cellToString(idx.cidade != null ? r[idx.cidade] : null, "text"),
      uf: cellToString(idx.uf != null ? r[idx.uf] : null, "text"),
      cep: cellToString(idx.cep != null ? r[idx.cep] : null, "text"),
      inicio: cellToString(idx.inicio != null ? r[idx.inicio] : null, "time"),
      fim: cellToString(idx.fim != null ? r[idx.fim] : null, "time"),
      tipo_os: cellToString(idx.tipo_os != null ? r[idx.tipo_os] : null, "text"),
    });
  }
  return { ok: true, rows, sheetName, totalDataRows: aoa.length - 1 };
}
