import { describe, expect, it } from "vitest";
import * as XLSX from "xlsx";
import { parseConnectXlsx } from "./parse-connect-xlsx";

function workbook(rows: unknown[][]): Uint8Array {
  const PCP = XLSX.utils.aoa_to_sheet(rows);
  return new Uint8Array(
    XLSX.write({ SheetNames: ["PCP"], Sheets: { PCP } }, { type: "array", bookType: "xlsx" }),
  );
}

describe("parseConnectXlsx", () => {
  it("e equivalente para ArrayBuffer manual e Uint8Array automatico", () => {
    const bytes = workbook([
      ["Data Cadastro", "Técnico", "COD", "Endereço", "Número", "Cidade", "CEP", "Início", "Fim"],
      [45872, "Maria", "123", "Rua A", "10", "Fortaleza", "60000000", 0.5, 0.75],
    ]);
    const manualBuffer = Uint8Array.from(bytes).buffer;
    expect(parseConnectXlsx(manualBuffer)).toEqual(parseConnectXlsx(bytes));
  });
  it("rejeita planilha vazia", () => {
    expect(parseConnectXlsx(workbook([["Data Cadastro"]]))).toEqual({
      ok: false,
      error: "empty_sheet",
    });
  });
  it("informa cabecalhos ausentes", () => {
    const result = parseConnectXlsx(workbook([["Data Cadastro"], [45872]]));
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.missing).toContain("tecnico");
  });
});
