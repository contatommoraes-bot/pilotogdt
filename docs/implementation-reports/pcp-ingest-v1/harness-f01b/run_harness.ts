// F0.1-B — Harness de comparação parser + adaptador.
// - Executa parser oráculo (import.tsx) e parser compartilhado sobre os MESMOS bytes.
// - Aplica adaptConnectRows em ambas as saídas.
// - NÃO chama runImportPipeline, não acessa banco, não cria import_batches,
//   não insere technicians ou raw_attendances.
// - Emite APENAS agregados no stdout (sem valores individuais de células).
import { readFileSync } from "node:fs";
import { parseOracle } from "./oracle_parser.mjs";
import { parseConnectXlsx } from "../../../../src/lib/import/parse-connect-xlsx.ts";
import { adaptConnectRows } from "../../../../src/lib/import/adapters/connect.ts";

const FIXTURE = process.argv[2];
if (!FIXTURE) { console.error("uso: run_harness.ts <fixture.xlsx>"); process.exit(2); }

const bytes = readFileSync(FIXTURE);
const ab = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);

const A = parseOracle(ab);
const B = parseConnectXlsx(ab);
if (!A.ok || !B.ok) { console.error("parser fail", { A, B }); process.exit(3); }

// 1) Reconfirmação campo-a-campo (deve permanecer 0 diferenças)
const FIELDS = Object.keys(A.rows[0]);
let rawDiffs = 0, comparisons = 0;
if (A.rows.length !== B.rows.length) rawDiffs++;
const n = Math.min(A.rows.length, B.rows.length);
for (let i = 0; i < n; i++) for (const f of FIELDS) { comparisons++; if (A.rows[i][f] !== B.rows[i][f]) rawDiffs++; }

// 2) Adaptador sobre A e B
const RA = await adaptConnectRows(A.rows);
const RB = await adaptConnectRows(B.rows);

// 3) Comparação estrutural das saídas do adaptador
function agg(r) {
  const reasonsTotal = r.totalRows - r.prepared.length;
  const ufFallback = r.warnings.find((w) => /UF ausente/.test(w));
  return {
    totalRows: r.totalRows,
    prepared: r.prepared.length,
    invalidCodDiscarded: r.invalidCodDiscarded,
    invalidRowsDiscarded: r.invalidRowsDiscarded,
    rejectedTotal: reasonsTotal,
    warningsCount: r.warnings.length,
    ufFallbackWarning: ufFallback ?? null,
    hashes: r.prepared.map((p) => p.attendance_hash),
  };
}
const aA = agg(RA), aB = agg(RB);

// 4) Diff campo-a-campo entre NormalizedAttendance[] de A e B
const NFIELDS = Object.keys(RA.prepared[0] ?? {});
let adaptDiffs = 0, adaptComparisons = 0;
const na = Math.min(RA.prepared.length, RB.prepared.length);
if (RA.prepared.length !== RB.prepared.length) adaptDiffs++;
for (let i = 0; i < na; i++) for (const f of NFIELDS) { adaptComparisons++; if (RA.prepared[i][f] !== RB.prepared[i][f]) adaptDiffs++; }

// 5) Comparação de hashes (ordem preservada)
let hashDiffs = 0;
for (let i = 0; i < na; i++) if (aA.hashes[i] !== aB.hashes[i]) hashDiffs++;

// 6) Contagens agregadas por campo normalizado (não-nulo)
function nonNullCounts(rows) {
  const c = {};
  for (const f of NFIELDS) c[f] = 0;
  for (const r of rows) for (const f of NFIELDS) if (r[f] !== null && r[f] !== undefined && r[f] !== "") c[f]++;
  return c;
}

// 7) Fallback UF (PA) e split numero-bairro — contagens agregadas em RA
let ufIsPA = 0, splitApplied = 0, codDiscardedSample = RA.invalidCodDiscarded;
for (const r of RA.prepared) {
  if (r.uf === "PA") ufIsPA++;
  if ((r.number_raw ?? "").includes("-")) splitApplied++;
}

const out = {
  parser: {
    A_rows: A.rows.length, B_rows: B.rows.length,
    comparisons, rawDiffs, equal: rawDiffs === 0,
    sheetName: A.sheetName, totalDataRows: A.totalDataRows,
  },
  adapter: {
    A: aA, B: aB,
    adaptComparisons, adaptDiffs, hashDiffs,
    equal: adaptDiffs === 0 && hashDiffs === 0 &&
      aA.totalRows === aB.totalRows && aA.prepared === aB.prepared &&
      aA.invalidCodDiscarded === aB.invalidCodDiscarded &&
      aA.invalidRowsDiscarded === aB.invalidRowsDiscarded &&
      aA.warningsCount === aB.warningsCount &&
      aA.ufFallbackWarning === aB.ufFallbackWarning,
  },
  aggregates_from_A: {
    nonNullCountsNormalized: nonNullCounts(RA.prepared),
    ufFallback_PA_count: ufIsPA,
    numeroSplitApplied: splitApplied,
    invalidCodDiscarded: codDiscardedSample,
  },
};
console.log(JSON.stringify(out, null, 2));
