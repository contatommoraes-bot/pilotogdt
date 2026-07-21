/**
 * ============================================================
 * RASCUNHO NÃO IMPLANTADO — Fase F0 (Plano Técnico v2)
 * ============================================================
 *
 * Localização provisória:  docs/drafts/ingest-pcp/index.ts
 * Localização em F3:       supabase/functions/ingest-pcp/index.ts
 *
 * Este arquivo NÃO fica em `supabase/functions/` propositalmente durante F0
 * para evitar deploy automático. Em F3 (não autorizada agora) ele será
 * movido para o caminho oficial das Edge Functions.
 *
 * ESCOPO DE F0
 * ------------
 *  - Provar que o parser compartilhado (parse-connect-xlsx.ts) compila em Deno.
 *  - Provar que os imports que serão usados pela função existem em Deno.
 *  - Serve apenas como bundle-target para `deno check`.
 *
 * O arquivo NÃO:
 *   - baixa objetos reais do Storage;
 *   - grava em `raw_attendances`, `import_batches` ou qualquer outra tabela;
 *   - aceita requisições reais;
 *   - lê secrets de produção;
 *   - roda em nenhum ambiente publicado.
 *
 * CONTRATO PLANEJADO (a formalizar em F3)
 * ---------------------------------------
 *  - method: POST
 *  - verify_jwt = false (a Edge Function autentica por HMAC próprio; a
 *    configuração explícita será registrada em `supabase/config.toml`
 *    apenas em F3, dentro de um bloco function-específico).
 *  - Headers exigidos:
 *      x-ingest-timestamp   (unix seconds, string)
 *      x-ingest-signature   (hex HMAC-SHA256 de `timestamp + "." + rawBody`)
 *      x-ingest-key-id      (opcional, id do secret ativo)
 *  - Body: JSON canônico idêntico ao `dados_pcp_latest.json` publicado.
 *  - Respostas por resultado da chamada (independente do estado da ingestão):
 *      202 accepted | 200 duplicate | 200 already_running | 400 stale_manifest
 *      | 401 invalid_signature | 400 invalid_path | 409 hash_mismatch | 5xx failed
 */

// ------------------------------------------------------------------
// Imports isomórficos (Deno + Node). Nenhum é chamado no F0.
// ------------------------------------------------------------------
// Nota: `parseConnectXlsx` reside em `src/lib/import/parse-connect-xlsx.ts`.
// Em F3, o arquivo será movido/duplicado para um caminho acessível pela
// Edge Function (import relativo). Aqui, o import é apenas simbólico:
//
//   import { parseConnectXlsx } from "../../parse-connect-xlsx.ts";
//
// Como este rascunho vive em `docs/drafts/`, deixamos o import comentado
// para não pretender resolução real durante F0.

// import { parseConnectXlsx } from "@/lib/import/parse-connect-xlsx";

// ------------------------------------------------------------------
// Constantes do contrato (a formalizar em F3).
// ------------------------------------------------------------------
const EXPECTED_BUCKET = "relatorios";
const INTERNAL_PREFIX_RE = /^pcp\/\d{4}-\d{2}-\d{2}\/[A-Za-z0-9._-]+\.xlsx$/;
const MAX_BYTES = 10 * 1024 * 1024;   // 10 MB (proposto no v2)
const HMAC_TOLERANCE_SECONDS = 300;   // ±5 min (proposto no v2)

type ChallengeOutcome =
  | "accepted"
  | "duplicate"
  | "already_running"
  | "stale_manifest"
  | "invalid_signature"
  | "invalid_path"
  | "hash_mismatch"
  | "failed";

/**
 * Deriva o caminho interno do bucket a partir do storage_path publicado.
 * `storage_path` publicado em `dados_pcp_latest.json` inicia com
 * "relatorios/", ou seja, contém o nome do bucket como primeiro segmento.
 *
 * Retorna `null` se o path for inválido, ambíguo, referenciar outro
 * bucket, conter `..`, `//`, prefixo absoluto ou extensão diferente de `.xlsx`.
 */
export function deriveInternalPath(externalPath: string): string | null {
  if (typeof externalPath !== "string" || externalPath.length === 0) return null;
  if (externalPath.includes("..")) return null;
  if (externalPath.includes("//")) return null;
  if (externalPath.startsWith("/")) return null;
  const prefix = `${EXPECTED_BUCKET}/`;
  if (!externalPath.startsWith(prefix)) return null;
  const internal = externalPath.slice(prefix.length);
  if (!INTERNAL_PREFIX_RE.test(internal)) return null;
  return internal;
}

/**
 * Placeholder de validação HMAC. NÃO usar em produção sem revisão de F3.
 * A implementação final compara em tempo constante e usa o rawBody exato
 * (sem re-serialização), buscando o secret pelo `x-ingest-key-id`.
 */
async function verifyHmacDraft(
  rawBody: Uint8Array,
  timestamp: string,
  signatureHex: string,
  secret: string,
): Promise<boolean> {
  const now = Math.floor(Date.now() / 1000);
  const ts = Number.parseInt(timestamp, 10);
  if (!Number.isFinite(ts)) return false;
  if (Math.abs(now - ts) > HMAC_TOLERANCE_SECONDS) return false;

  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    enc.encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const dot = enc.encode(".");
  const tsBytes = enc.encode(timestamp);
  const buf = new Uint8Array(tsBytes.length + dot.length + rawBody.length);
  buf.set(tsBytes, 0);
  buf.set(dot, tsBytes.length);
  buf.set(rawBody, tsBytes.length + dot.length);
  const sig = new Uint8Array(await crypto.subtle.sign("HMAC", key, buf));

  const expected = hexToBytes(signatureHex);
  if (!expected || expected.length !== sig.length) return false;
  // comparação em tempo constante
  let diff = 0;
  for (let i = 0; i < sig.length; i++) diff |= sig[i] ^ expected[i];
  return diff === 0;
}

function hexToBytes(hex: string): Uint8Array | null {
  if (!/^[0-9a-fA-F]+$/.test(hex) || hex.length % 2 !== 0) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

// ------------------------------------------------------------------
// Handler (rascunho, sem I/O real).
// ------------------------------------------------------------------
// eslint-disable-next-line @typescript-eslint/no-unused-vars
async function handler(req: Request): Promise<Response> {
  // Corpo cru é lido ANTES de qualquer parse para preservar bytes exatos.
  const rawBody = new Uint8Array(await req.arrayBuffer());
  if (rawBody.byteLength > MAX_BYTES) {
    return json(413, { outcome: "failed", reason: "body_too_large" });
  }

  const ts = req.headers.get("x-ingest-timestamp") ?? "";
  const sig = req.headers.get("x-ingest-signature") ?? "";
  // F0: secret real virá em F3 via `Deno.env.get("INGEST_HMAC_SECRET")`.
  const secret = ""; // deliberadamente vazio no rascunho.
  const hmacOk = secret.length > 0 && await verifyHmacDraft(rawBody, ts, sig, secret);
  if (!hmacOk) return json(401, outcome("invalid_signature"));

  let manifest: unknown;
  try {
    manifest = JSON.parse(new TextDecoder().decode(rawBody));
  } catch {
    return json(400, outcome("stale_manifest"));
  }

  const path = (manifest as { storage_path?: unknown })?.storage_path;
  if (typeof path !== "string") return json(400, outcome("invalid_path"));
  const internal = deriveInternalPath(path);
  if (!internal) return json(400, outcome("invalid_path"));

  // F3+: rpc_claim_pcp_ingestion → download → parseConnectXlsx(buffer)
  //       → adaptConnectRows → runImportPipeline → rpc_finalize_pcp_ingestion
  return json(202, outcome("accepted"));
}

function outcome(o: ChallengeOutcome): { outcome: ChallengeOutcome } {
  return { outcome: o };
}

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

// A Edge Function real registrará o handler com:
//   Deno.serve(handler);
// Aqui deixamos comentado para o rascunho não iniciar servidor durante
// qualquer bundle/check acidental.
//
// if (import.meta.main) Deno.serve(handler);

export { handler, verifyHmacDraft };
