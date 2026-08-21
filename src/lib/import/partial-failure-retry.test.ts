import { describe, expect, it, vi } from "vitest";
import { fetchEligibleRawAttendances } from "./consolidation-eligibility";
import { importConnectRows } from "./import-service";
import { recoverPendingImportRows } from "./retry-recovery";

type Batch = { id: string; data_source_id: string; file_hash: string; status: string };
type Raw = {
  id: string;
  attendance_hash: string;
  import_batch_id: string | null;
  operational_visit_id: string | null;
  consolidation_status: string | null;
};

class Query {
  private filters: Array<(row: Record<string, unknown>) => boolean> = [];
  private updateValue: Record<string, unknown> | null = null;
  private innerSuccess = false;

  constructor(
    private readonly table: "import_batches" | "raw_attendances",
    private readonly batches: Batch[],
    private readonly raw: Raw[],
  ) {}

  select(columns: string) {
    if (columns.includes("import_batches!inner")) this.innerSuccess = true;
    return this;
  }
  update(value: Record<string, unknown>) {
    this.updateValue = value;
    return this;
  }
  eq(column: string, value: unknown) {
    if (column === "import_batches.status") this.innerSuccess = value === "success";
    else this.filters.push((row) => row[column] === value);
    return this;
  }
  neq(column: string, value: unknown) {
    this.filters.push((row) => row[column] !== value);
    return this;
  }
  in(column: string, values: unknown[]) {
    this.filters.push((row) => values.includes(row[column]));
    return this;
  }
  is(column: string, value: unknown) {
    this.filters.push((row) => row[column] === value);
    return this;
  }
  not(column: string, _operator: string, value: unknown) {
    this.filters.push((row) => row[column] !== value);
    return this;
  }
  or() {
    this.filters.push(
      (row) => row.consolidation_status == null || row.consolidation_status === "pending",
    );
    return this;
  }
  then(resolve: (result: { data: Record<string, unknown>[]; error: null }) => void) {
    const source = this.table === "import_batches" ? this.batches : this.raw;
    let rows = source.filter((row) => this.filters.every((filter) => filter(row)));
    if (this.table === "raw_attendances" && this.innerSuccess) {
      rows = rows.filter(
        (row) =>
          this.batches.find((batch) => batch.id === (row as Raw).import_batch_id)?.status ===
          "success",
      );
    }
    if (this.updateValue) rows.forEach((row) => Object.assign(row, this.updateValue));
    resolve({ data: rows, error: null });
  }
}

function fakeDb(batches: Batch[], raw: Raw[]) {
  return {
    from: (table: "import_batches" | "raw_attendances") => new Query(table, batches, raw),
  };
}

const adapted = {
  totalRows: 2,
  invalidCodDiscarded: 0,
  invalidRowsDiscarded: 0,
  warnings: [],
  prepared: [{ attendance_hash: "h1" }, { attendance_hash: "h2" }],
};

describe("falha parcial e retry", () => {
  it("bloqueia error, reassocia pendentes e libera somente depois de success", async () => {
    const batches: Batch[] = [
      { id: "failed", data_source_id: "source", file_hash: "f".repeat(64), status: "detected" },
    ];
    const raw: Raw[] = [];
    const db = fakeDb(batches, raw);
    const operationalVisits: string[] = [];

    const failedController = {
      batchId: "failed",
      dataSourceId: "source",
      layoutVersion: "connect-v1",
      duplicate: false,
      markProcessing: vi.fn(async () => {
        batches[0].status = "processing";
      }),
      markSuccess: vi.fn(),
      markError: vi.fn(async () => {
        batches[0].status = "error";
      }),
    };
    await expect(
      importConnectRows({} as never, [{}] as never, failedController, {
        adapt: vi.fn().mockResolvedValue(adapted),
        pipeline: vi.fn(async () => {
          raw.push({
            id: "r1",
            attendance_hash: "h1",
            import_batch_id: "failed",
            operational_visit_id: null,
            consolidation_status: "pending",
          });
          throw new Error("partial_failure");
        }),
      }),
    ).rejects.toThrow("partial_failure");

    const blocked = await fetchEligibleRawAttendances(db as never);
    operationalVisits.push(...blocked.map((row) => row.id as string));
    expect(batches[0].status).toBe("error");
    expect(raw).toHaveLength(1);
    expect(blocked).toHaveLength(0);
    expect(operationalVisits).toHaveLength(0);

    batches.push({
      id: "retry",
      data_source_id: "source",
      file_hash: "f".repeat(64),
      status: "detected",
    });
    const retryController = {
      batchId: "retry",
      dataSourceId: "source",
      layoutVersion: "connect-v1",
      duplicate: false,
      markProcessing: vi.fn(async () => {
        batches[1].status = "processing";
      }),
      recoverPending: (hashes: string[]) =>
        recoverPendingImportRows(db as never, {
          batchId: "retry",
          dataSourceId: "source",
          fileHash: "f".repeat(64),
          attendanceHashes: hashes,
        }),
      markSuccess: vi.fn(async () => {
        batches[1].status = "success";
      }),
      markError: vi.fn(async () => {
        batches[1].status = "error";
      }),
    };
    await importConnectRows({} as never, [{}] as never, retryController, {
      adapt: vi.fn().mockResolvedValue(adapted),
      pipeline: vi.fn(async () => {
        if (!raw.some((row) => row.attendance_hash === "h2"))
          raw.push({
            id: "r2",
            attendance_hash: "h2",
            import_batch_id: "retry",
            operational_visit_id: null,
            consolidation_status: "pending",
          });
        return {
          totalRows: 2,
          imported: 1,
          duplicatesIgnored: 1,
          invalidCodDiscarded: 0,
          invalidRowsDiscarded: 0,
          techniciansCreated: 0,
          techniciansCreatedNames: [],
          durationMs: 1,
          warnings: [],
        };
      }),
    });

    expect(raw.map((row) => row.import_batch_id)).toEqual(["retry", "retry"]);
    expect(new Set(raw.map((row) => row.attendance_hash)).size).toBe(2);
    expect(await fetchEligibleRawAttendances(db as never)).toHaveLength(2);
  });
});
