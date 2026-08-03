import { describe, expect, it, vi } from "vitest";
import {
  isValidAutomaticImportToken,
  normalizeHistoricalStoragePath,
  parseConnectManifest,
  parseSourceAccessResponse,
  reserveAutomaticBatch,
  sha256Hex,
  validateHistoricalBytes,
} from "./automatic-connect.server";

const bytes = new TextEncoder().encode("xlsx-test");

describe("contrato automatico", () => {
  it("valida manifesto, caminho, tamanho e hash", async () => {
    const sha = await sha256Hex(bytes);
    const manifest = parseConnectManifest({
      status: "success",
      reference_date: "2026-08-03",
      extracted_at: "2026-08-03T12:00:00.000Z",
      row_count: 1,
      size_bytes: bytes.length,
      sha256: sha,
      storage_path: "relatorios/pcp/2026-08-03/file.xlsx",
      github_run_id: "1",
    });
    expect(normalizeHistoricalStoragePath(manifest.storage_path)).toBe("pcp/2026-08-03/file.xlsx");
    await expect(validateHistoricalBytes(bytes, manifest)).resolves.toBeUndefined();
  });
  it("rejeita legado, travessia e status invalido", () => {
    expect(() => normalizeHistoricalStoragePath("relatorios/dados_pcp.xlsx")).toThrow(
      "storage_path_not_allowed",
    );
    expect(() => normalizeHistoricalStoragePath("relatorios/pcp/../file.xlsx")).toThrow();
    expect(() => parseConnectManifest({ status: "error" })).toThrow("manifest_status_invalid");
  });
  it("rejeita tamanho e hash reais divergentes", async () => {
    const sha = await sha256Hex(bytes);
    await expect(
      validateHistoricalBytes(bytes, { size_bytes: bytes.length + 1, sha256: sha }),
    ).rejects.toThrow("xlsx_size_mismatch");
    await expect(
      validateHistoricalBytes(bytes, { size_bytes: bytes.length, sha256: "0".repeat(64) }),
    ).rejects.toThrow("xlsx_sha256_mismatch");
  });
  it("aceita somente resposta autenticada com URL assinada HTTPS", async () => {
    const sha = await sha256Hex(bytes);
    const manifest = {
      status: "success",
      reference_date: "2026-08-03",
      extracted_at: "2026-08-03T12:00:00.000Z",
      row_count: 1,
      size_bytes: bytes.length,
      sha256: sha,
      storage_path: "relatorios/pcp/2026-08-03/file.xlsx",
      github_run_id: null,
    };
    expect(
      parseSourceAccessResponse({
        manifest,
        signed_url: "https://source.example/storage/signed/file",
      }).signedUrl,
    ).toContain("source.example");
    expect(() =>
      parseSourceAccessResponse({ manifest, signed_url: "http://source.example/file" }),
    ).toThrow("source_signed_url_invalid");
  });
  it("exige Bearer valido com comparacao segura", async () => {
    process.env.PCP_AUTO_IMPORT_TOKEN = "test-token";
    await expect(isValidAutomaticImportToken(null)).resolves.toBe(false);
    await expect(isValidAutomaticImportToken("Bearer errado")).resolves.toBe(false);
    await expect(isValidAutomaticImportToken("Bearer test-token")).resolves.toBe(true);
    delete process.env.PCP_AUTO_IMPORT_TOKEN;
  });
});

describe("idempotencia automatica", () => {
  it("polling de success retorna o lote existente sem criar outro", async () => {
    const sourceQuery = {
      select: () => ({
        eq: () => ({
          eq: () => ({ single: async () => ({ data: { id: "source-1" }, error: null }) }),
        }),
      }),
    };
    const insert = vi.fn(() => ({
      select: () => ({ single: async () => ({ data: null, error: { code: "23505" } }) }),
    }));
    const activeQuery = {
      select: () => ({
        eq: () => ({
          eq: () => ({
            in: () => ({
              limit: () => ({
                maybeSingle: async () => ({ data: { id: "batch-success" }, error: null }),
              }),
            }),
          }),
        }),
      }),
    };
    const db = {
      from: vi.fn((table: string) =>
        table === "data_sources" ? sourceQuery : { insert, ...activeQuery },
      ),
    };
    const manifest = parseConnectManifest({
      status: "success",
      reference_date: "2026-08-03",
      extracted_at: "2026-08-03T12:00:00Z",
      row_count: 1,
      size_bytes: 9,
      sha256: "a".repeat(64),
      storage_path: "relatorios/pcp/2026-08-03/file.xlsx",
      github_run_id: null,
    });

    await expect(reserveAutomaticBatch(manifest, "file.xlsx", db as never)).resolves.toEqual({
      id: "batch-success",
      sourceId: "source-1",
      duplicate: true,
    });
    expect(insert).toHaveBeenCalledOnce();
  });
});
