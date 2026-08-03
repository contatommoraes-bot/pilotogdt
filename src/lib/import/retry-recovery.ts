import type { SupabaseClient } from "@supabase/supabase-js";

export async function recoverPendingImportRows(
  db: SupabaseClient,
  input: { batchId: string; dataSourceId: string; fileHash: string; attendanceHashes: string[] },
): Promise<number> {
  if (input.attendanceHashes.length === 0) return 0;
  const { data: failedBatches, error: batchError } = await db
    .from("import_batches")
    .select("id")
    .eq("data_source_id", input.dataSourceId)
    .eq("file_hash", input.fileHash.toLowerCase())
    .eq("status", "error")
    .neq("id", input.batchId);
  if (batchError) throw new Error("import_retry_lookup_failed");
  const failedIds = (failedBatches ?? []).map((batch) => batch.id as string);
  if (failedIds.length === 0) return 0;

  let recovered = 0;
  const chunkSize = 200;
  for (let offset = 0; offset < input.attendanceHashes.length; offset += chunkSize) {
    const hashes = input.attendanceHashes.slice(offset, offset + chunkSize);
    const { data, error } = await db
      .from("raw_attendances")
      .update({ import_batch_id: input.batchId })
      .in("import_batch_id", failedIds)
      .in("attendance_hash", hashes)
      .is("operational_visit_id", null)
      .or("consolidation_status.is.null,consolidation_status.eq.pending")
      .select("id");
    if (error) throw new Error("import_retry_reassociation_failed");
    recovered += data?.length ?? 0;
  }
  return recovered;
}
