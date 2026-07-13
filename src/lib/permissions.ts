/**
 * Helpers de permissão client-side (Fase 2).
 * NUNCA confiar somente nestes helpers: as funções server-side validam.
 * Aqui usamos para ocultar/desabilitar ações e exibir mensagens claras.
 */
import type { UserProfileRow } from "@/lib/api/user-management.functions";

export type Role =
  | "admin"
  | "gerencia"
  | "coordenacao"
  | "supervisao"
  | "supervisor" // legado
  | "consulta";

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
  | "manage_teams"
  | "manage_operational_areas"
  | "manage_downtime_codes"
  | "manage_service_groups";

const RULES: Record<Role, Set<ActionKey>> = {
  admin: new Set([
    "import","consolidate","manage_base","fix_geo","retry_geocode",
    "calculate_route","add_manual_stop","exclude_waypoint","edit_sequence",
    "approve_route","reopen_route","manage_users","manage_teams","manage_operational_areas",
  ]),
  gerencia: new Set([
    "import","consolidate","manage_base","fix_geo","retry_geocode",
    "calculate_route","add_manual_stop","exclude_waypoint","edit_sequence",
    "approve_route","reopen_route","manage_teams","manage_operational_areas",
  ]),
  coordenacao: new Set([
    "import","consolidate","manage_base","fix_geo","retry_geocode",
    "calculate_route","add_manual_stop","exclude_waypoint","edit_sequence",
    "approve_route","reopen_route","manage_teams","manage_operational_areas",
  ]),
  supervisao: new Set([
    "manage_base","fix_geo","retry_geocode","calculate_route",
    "add_manual_stop","exclude_waypoint","edit_sequence","approve_route",
  ]),
  supervisor: new Set([
    "manage_base","fix_geo","retry_geocode","calculate_route",
    "add_manual_stop","exclude_waypoint","edit_sequence","approve_route",
  ]),
  consulta: new Set([]),
};

export function isActive(profile: UserProfileRow | null | undefined): boolean {
  return !!profile && profile.status === "active";
}

export function roleOf(profile: UserProfileRow | null | undefined): Role | null {
  if (!isActive(profile)) return null;
  return (profile!.role as Role) ?? null;
}

export function can(
  profile: UserProfileRow | null | undefined,
  action: ActionKey,
): boolean {
  const r = roleOf(profile);
  if (!r) return false;
  return RULES[r]?.has(action) ?? false;
}

export function isReadOnly(profile: UserProfileRow | null | undefined): boolean {
  return roleOf(profile) === "consulta";
}

export function isManagement(profile: UserProfileRow | null | undefined): boolean {
  const r = roleOf(profile);
  return r === "admin" || r === "gerencia" || r === "coordenacao";
}

export const READ_ONLY_MESSAGE = "Seu perfil possui acesso somente para consulta.";
export const REOPEN_BLOCKED_MESSAGE =
  "Rota bloqueada. Solicite reabertura à Coordenação.";
