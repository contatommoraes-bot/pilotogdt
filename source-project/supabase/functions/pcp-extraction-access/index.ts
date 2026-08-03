import { createClient } from "npm:@supabase/supabase-js@2";

const BUCKET = "relatorios";
const MANIFEST_PATH = "dados_pcp_latest.json";
const SIGNED_URL_TTL_SECONDS = 60;

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });
}

async function tokenMatches(header: string | null, expected: string | undefined): Promise<boolean> {
  if (!header?.startsWith("Bearer ") || !expected) return false;
  const encoder = new TextEncoder();
  const [provided, configured] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(header.slice(7))),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  const a = new Uint8Array(provided);
  const b = new Uint8Array(configured);
  let difference = a.length ^ b.length;
  for (let index = 0; index < Math.min(a.length, b.length); index++)
    difference |= a[index] ^ b[index];
  return difference === 0;
}

function historicalPath(manifest: unknown): string {
  if (!manifest || typeof manifest !== "object") throw new Error("invalid_manifest");
  const storagePath = (manifest as Record<string, unknown>).storage_path;
  if (typeof storagePath !== "string" || !storagePath.startsWith(`${BUCKET}/`))
    throw new Error("invalid_path");
  const path = storagePath.slice(`${BUCKET}/`.length);
  if (!/^pcp\/\d{4}-\d{2}-\d{2}\/[A-Za-z0-9._-]+\.xlsx$/.test(path) || path.includes("..")) {
    throw new Error("invalid_path");
  }
  return path;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json(405, { error: "method_not_allowed" });
  if (
    !(await tokenMatches(
      request.headers.get("authorization"),
      Deno.env.get("PCP_GDT_ACCESS_TOKEN"),
    ))
  ) {
    return json(401, { error: "unauthorized" });
  }

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const serviceRole = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !serviceRole) throw new Error("not_configured");
    const storage = createClient(url, serviceRole, {
      auth: { persistSession: false, autoRefreshToken: false },
    }).storage.from(BUCKET);

    const { data: manifestBlob, error: manifestError } = await storage.download(MANIFEST_PATH);
    if (manifestError || !manifestBlob) throw new Error("manifest_unavailable");
    const manifest = JSON.parse(await manifestBlob.text());
    const path = historicalPath(manifest);
    const { data: signed, error: signedError } = await storage.createSignedUrl(
      path,
      SIGNED_URL_TTL_SECONDS,
    );
    if (signedError || !signed?.signedUrl) throw new Error("signing_failed");

    return json(200, {
      manifest,
      signed_url: signed.signedUrl,
      expires_in: SIGNED_URL_TTL_SECONDS,
    });
  } catch {
    return json(500, { error: "source_access_failed" });
  }
});
