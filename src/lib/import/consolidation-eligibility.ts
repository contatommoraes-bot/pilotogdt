import type { SupabaseClient } from "@supabase/supabase-js";

const PENDING = "consolidation_status.is.null,consolidation_status.eq.pending";

/**
 * Mantem o legado sem lote e publica linhas com lote somente depois do success.
 */
export async function fetchEligibleRawAttendances(supabase: SupabaseClient) {
  const [legacy, completed] = await Promise.all([
    supabase
      .from("raw_attendances")
      .select("*")
      .is("import_batch_id", null)
      .is("operational_visit_id", null)
      .or(PENDING),
    supabase
      .from("raw_attendances")
      .select("*, import_batches!inner(status)")
      .not("import_batch_id", "is", null)
      .eq("import_batches.status", "success")
      .is("operational_visit_id", null)
      .or(PENDING),
  ]);

  if (legacy.error) throw legacy.error;
  if (completed.error) throw completed.error;
  return [...(legacy.data ?? []), ...(completed.data ?? [])];
}

export async function countEligibleRawAttendances(supabase: SupabaseClient): Promise<number> {
  const [legacy, completed] = await Promise.all([
    supabase
      .from("raw_attendances")
      .select("id", { count: "exact", head: true })
      .is("import_batch_id", null)
      .is("operational_visit_id", null)
      .or(PENDING),
    supabase
      .from("raw_attendances")
      .select("id, import_batches!inner(status)", { count: "exact", head: true })
      .not("import_batch_id", "is", null)
      .eq("import_batches.status", "success")
      .is("operational_visit_id", null)
      .or(PENDING),
  ]);

  if (legacy.error) throw legacy.error;
  if (completed.error) throw completed.error;
  return (legacy.count ?? 0) + (completed.count ?? 0);
}
