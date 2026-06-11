import { createServerFn } from "@tanstack/react-start";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";

/**
 * Linha bruta vinda do Excel já com os campos mapeados pelos
 * cabeçalhos esperados do Connect/TOA.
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
};

export type ImportReport = {
  totalRows: number;
  imported: number;
  duplicatesIgnored: number;
  invalidCodDiscarded: number;
  invalidRowsDiscarded: number;
  techniciansCreated: number;
  techniciansCreatedNames: string[];
  durationMs: number;
  warnings: string[];
};

const INVALID_COD_VALUES = new Set([
  "",
  "-",
  "0 - CONTRATO DESATRIBUÍDO",
  "0 - CONTRATO DESATRIBUIDO",
]);

/**
 * Normaliza texto: remove acentos, espaços duplicados, espaços nas pontas e caixa alta.
 */
function normalizeText(value: string | null | undefined): string {
  if (!value) return "";
  return value
    .toString()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "") // Remove acentos
    .replace(/\s+/g, " ") // Colapsa espaços internos
    .trim()
    .toUpperCase();
}

/**
 * Trata valores "vazios" (NULL, "", "-", "N/A", "NA") convertendo para null.
 */
function sanitizeEmpty(value: string | null | undefined): string | null {
  if (value === null || value === undefined) return null;
  const s = value.toString().trim().toUpperCase();
  if (s === "" || s === "-" || s === "N/A" || s === "NA") return null;
  return value.toString().trim();
}

/** Converte "02/05/2026" ou "2026-05-02" ou Date string em YYYY-MM-DD. */
function parseDate(v: string | null): string | null {
  if (!v) return null;
  const s = v.toString().trim();
  if (!s) return null;
  // dd/mm/yyyy
  const br = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  if (br) {
    const [, d, m, y] = br;
    return `${y}-${m.padStart(2, "0")}-${d.padStart(2, "0")}`;
  }
  // yyyy-mm-dd
  const iso = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
  if (iso) {
    const [, y, m, d] = iso;
    return `${y}-${m.padStart(2, "0")}-${d.padStart(2, "0")}`;
  }
  // tentativa final via Date
  const dt = new Date(s);
  if (!isNaN(dt.getTime())) {
    const y = dt.getFullYear();
    const m = String(dt.getMonth() + 1).padStart(2, "0");
    const d = String(dt.getDate()).padStart(2, "0");
    return `${y}-${m}-${d}`;
  }
  return null;
}

/** Converte "HH:MM" ou "HH:MM:SS" em "HH:MM:SS" (ou null). */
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

export const importAttendances = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: { rows: RawExcelRow[] }) => {
    if (!data || !Array.isArray(data.rows)) {
      throw new Error("rows deve ser um array");
    }
    return data;
  })
  .handler(async ({ data, context }) => {
    const t0 = Date.now();
    const { supabase } = context;
    const rows = data.rows;

    const report: ImportReport = {
      totalRows: rows.length,
      imported: 0,
      duplicatesIgnored: 0,
      invalidCodDiscarded: 0,
      invalidRowsDiscarded: 0,
      techniciansCreated: 0,
      techniciansCreatedNames: [],
      durationMs: 0,
      warnings: [],
    };

    // 1) Filtra por COD inválido + linhas estruturalmente inválidas e prepara hashes.
    type Prepared = {
      registration_date: string;
      technician_name_original: string;
      normalized_technician: string;
      work_order: string | null;
      service_order: string;
      contract_number: string | null;
      cod: string;
      destination_address: string;
      normalized_address: string;
      numero: string | null;
      complemento: string | null;
      bairro: string | null;
      cidade: string | null;
      uf: string;
      cep: string | null;
      start_time: string | null;
      end_time: string | null;
      attendance_hash: string;
      // Novos campos
      street_name: string | null;
      number_raw: string | null;
      house_number: string | null;
      neighborhood: string | null;
      full_geocode_address: string | null;
    };

    const prepared: Prepared[] = [];

    let ufFallbackCount = 0;

    for (const r of rows) {
      const codRaw = (r.cod ?? "").toString().trim();
      if (INVALID_COD_VALUES.has(codRaw.toUpperCase())) {
        report.invalidCodDiscarded++;
        continue;
      }

      const tech = (r.tecnico ?? "").toString().trim();
      const addr = (r.endereco ?? "").toString().trim();
      const regDate = parseDate(r.data_cadastro);

      if (!tech || !addr || !regDate || !codRaw) {
        report.invalidRowsDiscarded++;
        continue;
      }

      const wo = sanitizeEmpty(r.wo);
      const os = (r.os ?? "").toString().trim();
      const contract = sanitizeEmpty(r.contrato);
      const start = parseTime(r.inicio);
      const end = parseTime(r.fim);
      
      const rawNum = r.numero?.toString().trim() || "";
      
      // Regra de parsing para a coluna "Número" (ex: "684 - CRUZEIRO")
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
      // Prioriza o bairro extraído do "Número" se existir
      const bairro = (bairroExtraido || bairroOriginal) || null;
      
      // Cidade real da linha (obrigatório do Excel agora)
      const cidade = r.cidade?.toString().trim() || null;
      
      let uf = r.uf?.toString().trim();
      if (!uf) {
        uf = "PA";
        ufFallbackCount++;
      }
      
      const cep = r.cep?.toString().trim() || null;

      // Se a cidade for vazia, tentamos um fallback inteligente por técnico ou mantemos null
      // O Nominatim se comportará melhor com null do que com uma cidade errada.
      // Adicionamos um log se a cidade estiver vazia para auditoria futura.
      if (!cidade) {
        console.warn(`[Import] Linha sem cidade detectada para técnico ${tech} em ${regDate}`);
      }


      const fullAddrParts = [
        addr,
        numeroPorta,
        complemento,
        bairro,
        cidade,
        uf,
        "BRASIL"
      ].filter(Boolean);
      
      const fullAddr = fullAddrParts.join(", ");
      
      // Incluir CEP no final se existir para melhorar geocodificação
      const fullAddrWithCep = cep ? `${fullAddr}, ${cep}` : fullAddr;

      const hashSource = [
        regDate,
        normalizeText(tech),
        normalizeText(contract),
        normalizeText(wo),
        normalizeText(os),
        normalizeText(fullAddrWithCep), // Usa o endereço completo no hash agora
        start ?? "00:00:00",
        end ?? "00:00:00",
      ].join("|");
      const attendance_hash = await sha256Hex(hashSource);

      prepared.push({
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
        // Novos campos
        street_name: addr,
        number_raw: rawNum,
        house_number: numeroPorta,
        neighborhood: bairro,
        full_geocode_address: fullAddrWithCep
      });
    }

    if (ufFallbackCount > 0) {
      report.warnings.push(`UF ausente em ${ufFallbackCount} linha(s): usando PA como padrão.`);
    }

    if (prepared.length === 0) {
      report.durationMs = Date.now() - t0;
      return report;
    }

    // 2) Garante técnicos: busca existentes, cria os faltantes.
    const uniqueTechs = Array.from(
      new Map(
        prepared.map((p) => [
          p.normalized_technician,
          { normalized_name: p.normalized_technician, technician_name: p.technician_name_original },
        ]),
      ).values(),
    );

    const { data: existingTechs, error: techSelErr } = await supabase
      .from("technicians")
      .select("id, normalized_name")
      .in(
        "normalized_name",
        uniqueTechs.map((t) => t.normalized_name),
      );
    if (techSelErr) throw new Error(`Erro lendo técnicos: ${techSelErr.message}`);

    const techMap = new Map<string, string>();
    for (const t of existingTechs ?? []) techMap.set(t.normalized_name, t.id);

    const missing = uniqueTechs.filter((t) => !techMap.has(t.normalized_name));
    if (missing.length > 0) {
      const { data: inserted, error: techInsErr } = await supabase
        .from("technicians")
        .insert(missing)
        .select("id, normalized_name, technician_name");
      if (techInsErr) throw new Error(`Erro criando técnicos: ${techInsErr.message}`);
      for (const t of inserted ?? []) {
        techMap.set(t.normalized_name, t.id);
        report.techniciansCreated++;
        report.techniciansCreatedNames.push(t.technician_name);
      }
    }

    // 3) Filtra hashes já existentes no banco (dedup).
    const allHashes = prepared.map((p) => p.attendance_hash);
    const existingHashes = new Set<string>();
    
    // Chunking para evitar limites de payload ou complexidade de query excessiva
    const chunkSize = 500;
    for (let i = 0; i < allHashes.length; i += chunkSize) {
      const slice = allHashes.slice(i, i + chunkSize);
      try {
        const { data: existing, error } = await supabase
          .from("raw_attendances")
          .select("attendance_hash")
          .in("attendance_hash", slice);
          
        if (error) {
          console.error(`[Import] Erro na query de duplicidade (chunk ${i}):`, error);
          throw new Error(`Erro na query Supabase: ${error.message} (${error.code || 'sem código'})`);
        }
        
        for (const e of existing ?? []) {
          existingHashes.add(e.attendance_hash as string);
        }
      } catch (err) {
        if (err instanceof Error && err.message.includes('fetch failed')) {
          console.error(`[Import] Falha de rede/fetch detectada no backend:`, err);
          throw new Error("Falha na comunicação com o banco de dados (fetch failed). Verifique a conectividade com o Supabase.");
        }
        throw err;
      }
    }

    // dedup também dentro do próprio batch
    const seenInBatch = new Set<string>();
    const toInsert = [];
    for (const p of prepared) {
      if (existingHashes.has(p.attendance_hash) || seenInBatch.has(p.attendance_hash)) {
        report.duplicatesIgnored++;
        continue;
      }
      seenInBatch.add(p.attendance_hash);
      toInsert.push({
        technician_id: techMap.get(p.normalized_technician)!,
        technician_name_original: p.technician_name_original,
        work_order: p.work_order,
        service_order: p.service_order,
        contract_number: p.contract_number,
        cod: p.cod,
        destination_address: p.destination_address,
        normalized_address: p.normalized_address,
        numero: p.numero,
        complemento: p.complemento,
        bairro: p.bairro,
        cidade: p.cidade,
        uf: p.uf,
        cep: p.cep,
        registration_date: p.registration_date,
        start_time: p.start_time,
        end_time: p.end_time,
        attendance_hash: p.attendance_hash,
        // Novos campos
        street_name: p.street_name,
        number_raw: p.number_raw,
        house_number: p.house_number,
        neighborhood: p.neighborhood,
        full_geocode_address: p.full_geocode_address
      });
    }

    // 4) Insere em chunks. Usa onConflict para suportar duplicatas concorrentes silenciosamente.
    const insertChunk = 500;
    for (let i = 0; i < toInsert.length; i += insertChunk) {
      const slice = toInsert.slice(i, i + insertChunk);
      const { data: ins, error } = await supabase
        .from("raw_attendances")
        .upsert(slice, { onConflict: "attendance_hash", ignoreDuplicates: true })
        .select("id");
      if (error) throw new Error(`Erro inserindo registros: ${error.message}`);
      const insertedCount = ins?.length ?? 0;
      report.imported += insertedCount;
      // qualquer diferença para slice.length veio de corrida concorrente -> trata como duplicata
      const skipped = slice.length - insertedCount;
      if (skipped > 0) report.duplicatesIgnored += skipped;
    }

    report.durationMs = Date.now() - t0;
    return report;
  });
