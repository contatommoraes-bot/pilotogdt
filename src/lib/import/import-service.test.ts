import { describe, expect, it, vi } from "vitest";
import { importConnectRows } from "./import-service";

const report = {
  totalRows: 1,
  imported: 1,
  duplicatesIgnored: 0,
  invalidCodDiscarded: 0,
  invalidRowsDiscarded: 0,
  techniciansCreated: 0,
  techniciansCreatedNames: [],
  durationMs: 1,
  warnings: [],
};
const adapted = {
  totalRows: 1,
  invalidCodDiscarded: 0,
  invalidRowsDiscarded: 0,
  warnings: [],
  prepared: [],
};
function controller(duplicate = false) {
  return {
    batchId: "b",
    dataSourceId: "s",
    layoutVersion: "connect-v1",
    duplicate,
    markProcessing: vi.fn().mockResolvedValue(undefined),
    markSuccess: vi.fn().mockResolvedValue(undefined),
    markError: vi.fn().mockResolvedValue(undefined),
  };
}

describe("servico compartilhado", () => {
  it("ignora duplicidade sem pipeline", async () => {
    const pipeline = vi.fn();
    const result = await importConnectRows({} as never, [{}] as never, controller(true), {
      pipeline,
    });
    expect(result.duplicatesIgnored).toBe(1);
    expect(pipeline).not.toHaveBeenCalled();
  });
  it("processa e finaliza na ordem", async () => {
    const batch = controller();
    await importConnectRows({} as never, [{}] as never, batch, {
      adapt: vi.fn().mockResolvedValue(adapted),
      pipeline: vi.fn().mockResolvedValue(report),
    });
    expect(batch.markProcessing).toHaveBeenCalledOnce();
    expect(batch.markSuccess).toHaveBeenCalledWith(report);
  });
  it("erro preserva sucesso anterior e permite retry", async () => {
    const first = controller();
    await expect(
      importConnectRows({} as never, [{}] as never, first, {
        adapt: vi.fn().mockResolvedValue(adapted),
        pipeline: vi.fn().mockRejectedValue(new Error("falha")),
      }),
    ).rejects.toThrow("falha");
    expect(first.markError).toHaveBeenCalled();
    expect(first.markSuccess).not.toHaveBeenCalled();
    const retry = controller();
    await expect(
      importConnectRows({} as never, [{}] as never, retry, {
        adapt: vi.fn().mockResolvedValue(adapted),
        pipeline: vi.fn().mockResolvedValue(report),
      }),
    ).resolves.toEqual(report);
  });
});
