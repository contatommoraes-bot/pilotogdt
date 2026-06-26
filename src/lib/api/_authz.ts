/**
 * Helpers de autorização server-side (Fase 2).
 * Centraliza checagem de perfil ativo, ações permitidas e escopo de técnico.
 *
 * Uso típico em server functions:
 *   await assertCanAct(context.supabase, context.userId, "calculate_route");
 *   await assertCanSeeTechnician(context.supabase, context.userId, techId);
 */

export type ActionKey =
  | "import"
  | "consolidate"
  | "manage_base"
  | "fix_geo"
  | "retry_geocode"
  | "calculate_route"
  | "add_manual_stop"
  | "exclude_waypoint"
  | "edit_sequence"
  | "approve_route"
  | "reopen_route"
  | "manage_users"
  | "manage_teams";

export type ProfileRow = {
  id: string;
  auth_user_id: string;
  role: string;
  status: string;
};

export async function getActiveProfile(supabase: any, userId: string): Promise<ProfileRow> {
  const { data, error } = await supabase
    .from("user_profiles")
    .select("id, auth_user_id, role, status")
    .eq("auth_user_id", userId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data) throw new Error("Forbidden: perfil não cadastrado.");
  if (data.status !== "active") {
    throw new Error("Forbidden: perfil inativo ou pendente.");
  }
  return data as ProfileRow;
}

export async function assertCanAct(
  supabase: any,
  userId: string,
  action: ActionKey,
): Promise<void> {
  // Garante perfil ativo antes do RPC (mensagem mais clara em erros comuns)
  await getActiveProfile(supabase, userId);
  const { data, error } = await supabase.rpc("can_perform_action", { _action: action });
  if (error) throw new Error(error.message);
  if (data !== true) {
    throw new Error("Seu perfil não tem permissão para esta ação.");
  }
}

/**
 * Retorna o conjunto de IDs visíveis ao usuário. `null` significa "todos"
 * (admin / gerência) — equivalente a sem filtro.
 */
export async function getVisibleTechnicianIds(
  supabase: any,
  userId: string,
): Promise<Set<string> | null> {
  const profile = await getActiveProfile(supabase, userId);
  if (profile.role === "admin" || profile.role === "gerencia") return null;
  const { data, error } = await supabase.rpc("my_visible_technician_ids");
  if (error) throw new Error(error.message);
  const ids: string[] = (data ?? []).map((row: any) =>
    typeof row === "string" ? row : row.my_visible_technician_ids ?? row.id ?? row,
  );
  return new Set(ids);
}

export async function assertCanSeeTechnician(
  supabase: any,
  userId: string,
  technicianId: string | null | undefined,
): Promise<void> {
  if (!technicianId) return;
  const visible = await getVisibleTechnicianIds(supabase, userId);
  if (visible === null) return; // admin/gerência
  if (!visible.has(technicianId)) {
    throw new Error("Sem acesso ao técnico solicitado para o seu perfil.");
  }
}

/**
 * Resolve o technician_id a partir de um route_id e verifica o escopo.
 */
export async function assertCanOperateRoute(
  supabase: any,
  userId: string,
  routeId: string,
): Promise<string> {
  const { data, error } = await supabase
    .from("routes")
    .select("technician_id")
    .eq("id", routeId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!data) throw new Error("Rota não encontrada.");
  await assertCanSeeTechnician(supabase, userId, data.technician_id);
  return data.technician_id as string;
}
