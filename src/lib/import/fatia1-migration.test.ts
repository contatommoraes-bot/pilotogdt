import { readFileSync } from "node:fs";
import { fileURLToPath, URL } from "node:url";
import { describe, expect, it } from "vitest";

const sql = readFileSync(
  fileURLToPath(
    new URL(
      "../../../supabase/migrations/20260803120000_fatia1_automatic_connect_import.sql",
      import.meta.url,
    ),
  ),
  "utf8",
);

describe("reserva concorrente da Fatia 1", () => {
  it("bloqueia detected, processing e success no mesmo hash", () => {
    expect(sql).toContain("CREATE UNIQUE INDEX IF NOT EXISTS import_batches_active_file_uk");
    expect(sql).toContain("status IN ('detected', 'processing', 'success')");
    expect(sql).toContain("EXCEPTION WHEN unique_violation");
  });
  it("mantem error e duplicate fora da unicidade para permitir retry", () => {
    const predicate = sql.match(/CREATE UNIQUE INDEX[\s\S]*?status IN \(([^)]+)\)/)?.[1] ?? "";
    expect(predicate).not.toContain("error");
    expect(predicate).not.toContain("duplicate");
  });
  it("interrompe a migration quando existem lotes running", () => {
    expect(sql).toContain("WHERE status = 'running'");
    expect(sql).toContain("Fatia 1 bloqueada:");
    expect(sql).toContain("IDs: %");
  });
});
