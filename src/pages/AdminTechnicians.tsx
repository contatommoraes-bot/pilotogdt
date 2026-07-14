import { useEffect, useMemo, useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";
import {
  Table, TableBody, TableCell, TableHead, TableHeader, TableRow,
} from "@/components/ui/table";
import {
  Select, SelectContent, SelectItem, SelectTrigger, SelectValue,
} from "@/components/ui/select";
import {
  Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle,
} from "@/components/ui/sheet";
import {
  Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle,
} from "@/components/ui/dialog";
import { AlertTriangle, Loader2, Search, ChevronLeft, ChevronRight, History } from "lucide-react";
import {
  listAdminTechnicians,
  setTechnicianActive,
  setTechnicianSupervisor,
  setTechnicianCoordinator,
  setTechnicianBaseAddressAdmin,
  updateTechnicianAdmin,
  listTechnicianAudit,
  listEligibleSupervisors,
  listEligibleCoordinators,
  getTechnicianAccessInfo,
  type AdminTechnicianRow,
  type AdminTechniciansListResult,
  type AdminTechniciansFilters,
  type PendingKey,
  type TechnicianAccessInfo,
} from "@/lib/api/admin-technicians.functions";
import { listOperationalAreas } from "@/lib/api/operational-areas.functions";
import { supabase } from "@/integrations/supabase/client";

const PENDING_LABELS: Record<PendingKey, string> = {
  no_base_address: "Sem endereço base",
  geo_pending: "GEO pendente",
  geo_failed: "GEO falha",
  geo_incomplete: "GEO incompleto",
  geo_valid: "GEO válido",
  no_area: "Sem área operacional",
  no_supervisor: "Sem supervisor",
  area_inactive: "Área inativa",
  supervisor_ineligible: "Supervisor inelegível",
  coordinator_ineligible: "Coordenador inelegível",
  login_dup: "Login duplicado",
  possible_name_duplicate: "Possível duplicidade de nome",
  inactive_recent: "Inativo com atendimento recente",
  no_active_assignment: "Sem vínculo ativo",
};

const PENDING_ORDER: PendingKey[] = [
  "no_base_address", "geo_pending", "geo_failed", "geo_incomplete",
  "no_area", "no_supervisor", "area_inactive",
  "supervisor_ineligible", "coordinator_ineligible",
  "login_dup", "possible_name_duplicate",
  "inactive_recent", "no_active_assignment",
];

const PAGE_SIZE = 50;

export default function AdminTechniciansPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();
  const canView =
    me?.status === "active" &&
    ["admin", "gerencia", "coordenacao", "supervisao", "supervisor"].includes(
      String(me?.role),
    );

  useEffect(() => {
    if (!meLoading && !canView) navigate({ to: "/routes" });
  }, [meLoading, canView, navigate]);

  if (!meLoading && !canView) {
    return (
      <div className="flex min-h-screen items-center justify-center text-sm text-muted-foreground">
        Acesso não autorizado.
      </div>
    );
  }

  return (
    <AppShell>
      <main className="container mx-auto px-6 py-8 space-y-6">
        <header>
          <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
            Administração
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">
            Técnicos — Gestão Administrativa
          </h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Diagnóstico, responsáveis e configurações administrativas dos técnicos. Alterações
            aqui não modificam KM, snapshots ou histórico já registrado.
          </p>
        </header>
        <AdminTechniciansPanel />
      </main>
    </AppShell>
  );
}

function AdminTechniciansPanel() {
  const list = useServerFn(listAdminTechnicians);

  const [tab, setTab] = useState<"all" | "pending">("all");
  const [search, setSearch] = useState("");
  const [debounced, setDebounced] = useState("");
  const [active, setActive] = useState<"all" | "true" | "false">("all");
  const [areaId, setAreaId] = useState<string>("all");
  const [pending, setPending] = useState<PendingKey | "all">("all");
  const [page, setPage] = useState(0);
  const [selectedId, setSelectedId] = useState<string | null>(null);

  useEffect(() => {
    const t = setTimeout(() => setDebounced(search.trim()), 300);
    return () => clearTimeout(t);
  }, [search]);

  useEffect(() => {
    setPage(0);
  }, [debounced, active, areaId, pending, tab]);

  const filters = useMemo<AdminTechniciansFilters>(() => {
    const f: AdminTechniciansFilters = {};
    if (debounced) f.search = debounced;
    if (active !== "all") f.active = active === "true";
    if (areaId !== "all") f.operational_area_id = areaId;
    if (tab === "pending" && pending !== "all") f.pending = pending;
    return f;
  }, [debounced, active, areaId, pending, tab]);

  const queryKey = ["admin-technicians", filters, page] as const;
  const { data, isLoading, isFetching, error, refetch } = useQuery({
    queryKey,
    queryFn: () =>
      list({
        data: {
          filters,
          sort: "technician_name",
          dir: "asc",
          limit: PAGE_SIZE,
          offset: page * PAGE_SIZE,
        },
      }) as Promise<AdminTechniciansListResult>,
  });

  const totalPages = data ? Math.max(1, Math.ceil(data.total / PAGE_SIZE)) : 1;

  return (
    <div className="space-y-4">
      <Tabs value={tab} onValueChange={(v) => setTab(v as any)}>
        <TabsList>
          <TabsTrigger value="all">Todos</TabsTrigger>
          <TabsTrigger value="pending">Pendências</TabsTrigger>
        </TabsList>
      </Tabs>

      <Card>
        <CardHeader className="pb-2">
          <CardTitle className="text-base">Filtros</CardTitle>
        </CardHeader>
        <CardContent>
          <div className="grid gap-3 md:grid-cols-4">
            <div className="space-y-1 md:col-span-2">
              <Label>Buscar</Label>
              <div className="relative">
                <Search className="pointer-events-none absolute left-2 top-1/2 h-4 w-4 -translate-y-1/2 text-muted-foreground" />
                <Input
                  className="pl-8"
                  placeholder="Nome, login, segmento…"
                  value={search}
                  onChange={(e) => setSearch(e.target.value)}
                />
              </div>
            </div>
            <div className="space-y-1">
              <Label>Status</Label>
              <Select value={active} onValueChange={(v) => setActive(v as any)}>
                <SelectTrigger><SelectValue /></SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">Todos</SelectItem>
                  <SelectItem value="true">Ativos</SelectItem>
                  <SelectItem value="false">Inativos</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <AreaFilter value={areaId} onChange={setAreaId} />
            {tab === "pending" && (
              <div className="space-y-1 md:col-span-2">
                <Label>Tipo de pendência</Label>
                <Select value={pending} onValueChange={(v) => setPending(v as any)}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    <SelectItem value="all">Qualquer pendência</SelectItem>
                    {PENDING_ORDER.map((k) => (
                      <SelectItem key={k} value={k}>{PENDING_LABELS[k]}</SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </div>
            )}
          </div>
        </CardContent>
      </Card>

      <Card>
        <CardHeader className="flex flex-row items-center justify-between pb-2">
          <CardTitle className="text-base">
            {data ? `${data.total} técnico${data.total === 1 ? "" : "s"}` : "Carregando…"}
            {isFetching && !isLoading && (
              <Loader2 className="ml-2 inline h-3 w-3 animate-spin text-muted-foreground" />
            )}
          </CardTitle>
          <div className="text-xs text-muted-foreground">
            {data?.can_manage ? "Modo gestão" : "Somente leitura"}
          </div>
        </CardHeader>
        <CardContent>
          {error && (
            <div className="rounded-md border border-destructive/40 bg-destructive/5 p-3 text-sm text-destructive">
              Erro: {(error as Error).message}
              <Button size="sm" variant="outline" className="ml-3" onClick={() => refetch()}>
                Tentar novamente
              </Button>
            </div>
          )}
          {isLoading ? (
            <div className="flex items-center gap-2 py-8 text-sm text-muted-foreground">
              <Loader2 className="h-4 w-4 animate-spin" /> Carregando técnicos…
            </div>
          ) : (data?.rows.length ?? 0) === 0 ? (
            <div className="py-10 text-center text-sm text-muted-foreground">
              Nenhum técnico encontrado com os filtros atuais.
            </div>
          ) : (
            <div className="overflow-x-auto">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Nome</TableHead>
                    <TableHead>Login</TableHead>
                    <TableHead>Segmento</TableHead>
                    <TableHead>Status</TableHead>
                    <TableHead>Base / GEO</TableHead>
                    <TableHead>Pendências</TableHead>
                    <TableHead className="text-right">Ações</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {data!.rows.map((r) => (
                    <TableRow key={r.id} className="cursor-pointer" onClick={() => setSelectedId(r.id)}>
                      <TableCell className="font-medium">{r.technician_name}</TableCell>
                      <TableCell className="text-xs">{r.login || "—"}</TableCell>
                      <TableCell className="text-xs">{r.segmento || "—"}</TableCell>
                      <TableCell>
                        <Badge variant={r.active ? "default" : "secondary"}>
                          {r.active ? "Ativo" : "Inativo"}
                        </Badge>
                      </TableCell>
                      <TableCell><GeoBadge state={r.geo_state} hasBase={!!r.base_address_id} /></TableCell>
                      <TableCell><PendingSummary row={r} /></TableCell>
                      <TableCell className="text-right">
                        <Button
                          size="sm"
                          variant="outline"
                          onClick={(e) => {
                            e.stopPropagation();
                            setSelectedId(r.id);
                          }}
                        >
                          Detalhes
                        </Button>
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </div>
          )}

          {data && data.total > PAGE_SIZE && (
            <div className="mt-4 flex items-center justify-between text-xs text-muted-foreground">
              <div>Página {page + 1} de {totalPages}</div>
              <div className="flex gap-2">
                <Button size="sm" variant="outline" disabled={page === 0} onClick={() => setPage((p) => Math.max(0, p - 1))}>
                  <ChevronLeft className="h-3 w-3" /> Anterior
                </Button>
                <Button size="sm" variant="outline" disabled={page + 1 >= totalPages} onClick={() => setPage((p) => p + 1)}>
                  Próxima <ChevronRight className="h-3 w-3" />
                </Button>
              </div>
            </div>
          )}
        </CardContent>
      </Card>

      <TechnicianDetailsSheet
        id={selectedId}
        canManage={data?.can_manage ?? false}
        isMgmt={data?.is_mgmt ?? false}
        onClose={() => setSelectedId(null)}
        rows={data?.rows ?? []}
      />
    </div>
  );
}

function AreaFilter({ value, onChange }: { value: string; onChange: (v: string) => void }) {
  const fn = useServerFn(listOperationalAreas);
  const { data } = useQuery({
    queryKey: ["areas-select"],
    queryFn: () => fn({ data: { status: "all" } }),
    staleTime: 5 * 60_000,
  });
  return (
    <div className="space-y-1">
      <Label>Área operacional</Label>
      <Select value={value} onValueChange={onChange}>
        <SelectTrigger><SelectValue /></SelectTrigger>
        <SelectContent>
          <SelectItem value="all">Todas</SelectItem>
          {(data ?? []).map((a) => (
            <SelectItem key={a.id} value={a.id}>
              {a.name} ({a.city}/{a.state})
            </SelectItem>
          ))}
        </SelectContent>
      </Select>
    </div>
  );
}

function GeoBadge({ state, hasBase }: { state: AdminTechnicianRow["geo_state"]; hasBase: boolean }) {
  if (!hasBase) return <Badge variant="destructive">Sem base</Badge>;
  if (state === "valid") return <Badge className="bg-emerald-600 hover:bg-emerald-600">Válido</Badge>;
  if (state === "incomplete") return <Badge className="bg-amber-500 hover:bg-amber-500">Incompleto</Badge>;
  if (state === "failed") return <Badge variant="destructive">Falha</Badge>;
  if (state === "pending") return <Badge variant="secondary">Pendente</Badge>;
  return <Badge variant="outline">—</Badge>;
}

function PendingSummary({ row }: { row: AdminTechnicianRow }) {
  if (!row.flags) return <span className="text-xs text-muted-foreground">—</span>;
  const active: PendingKey[] = [];
  for (const k of PENDING_ORDER) {
    if (k === "geo_pending" || k === "geo_failed" || k === "geo_incomplete" || k === "geo_valid") continue;
    if ((row.flags as any)[k]) active.push(k);
  }
  if (row.geo_state === "pending") active.unshift("geo_pending");
  if (row.geo_state === "failed") active.unshift("geo_failed");
  if (row.geo_state === "incomplete") active.unshift("geo_incomplete");
  if (active.length === 0) {
    return <span className="text-xs text-emerald-700">Sem pendências</span>;
  }
  return (
    <div className="flex flex-wrap gap-1">
      {active.slice(0, 3).map((k) => (
        <Badge key={k} variant="outline" className="text-[10px] font-normal">
          <AlertTriangle className="mr-1 h-3 w-3 text-amber-500" />
          {PENDING_LABELS[k]}
        </Badge>
      ))}
      {active.length > 3 && (
        <Badge variant="outline" className="text-[10px] font-normal">+{active.length - 3}</Badge>
      )}
    </div>
  );
}

/* ================== DETALHES ================== */

type ModalKey = null | "active" | "supervisor" | "coordinator" | "admin" | "base";

function TechnicianDetailsSheet({
  id, canManage, isMgmt, onClose, rows,
}: {
  id: string | null;
  canManage: boolean;
  isMgmt: boolean;
  onClose: () => void;
  rows: AdminTechnicianRow[];
}) {
  const row = useMemo(() => rows.find((r) => r.id === id) ?? null, [rows, id]);
  const [modal, setModal] = useState<ModalKey>(null);
  const open = !!id;

  useEffect(() => {
    if (!id) setModal(null);
  }, [id]);

  return (
    <Sheet open={open} onOpenChange={(o) => { if (!o) onClose(); }}>
      <SheetContent side="right" className="w-full sm:max-w-xl overflow-y-auto">
        {row && (
          <>
            <SheetHeader>
              <SheetTitle>{row.technician_name}</SheetTitle>
              <SheetDescription>
                {row.login || "sem login"} · {row.segmento || "sem segmento"} ·{" "}
                {row.active ? "Ativo" : "Inativo"}
              </SheetDescription>
            </SheetHeader>

            <div className="mt-4 space-y-4 text-sm">
              <DetailBlock label="Fonte de cadastro">
                {row.registration_source || "—"}
              </DetailBlock>
              <DetailBlock label="Base / GEO">
                <GeoBadge state={row.geo_state} hasBase={!!row.base_address_id} />
              </DetailBlock>
              {canManage && (
                <>
                  <DetailBlock label="Observações administrativas">
                    <div className="whitespace-pre-wrap text-xs text-muted-foreground">
                      {row.notes?.trim() || "—"}
                    </div>
                  </DetailBlock>
                  <FlagsPanel row={row} />
                </>
              )}

              <TechnicianAccessPanel technicianId={row.id} />

              {canManage && (
                <div className="flex flex-wrap gap-2 border-t pt-4">
                  <Button size="sm" variant="outline" onClick={() => setModal("active")}>
                    {row.active ? "Desativar" : "Ativar"}
                  </Button>
                  <Button size="sm" variant="outline" onClick={() => setModal("supervisor")}>
                    Definir supervisor responsável
                  </Button>
                  <Button size="sm" variant="outline" onClick={() => setModal("coordinator")}>
                    Definir coordenador
                  </Button>
                  <Button size="sm" variant="outline" onClick={() => setModal("base")}>
                    Endereço base
                  </Button>
                  <Button size="sm" variant="outline" onClick={() => setModal("admin")}>
                    Editar admin.
                  </Button>
                </div>
              )}

              {canManage && <AuditPanel id={row.id} />}
            </div>

            {modal === "active" && (
              <ActiveModal row={row} onClose={() => setModal(null)} />
            )}
            {modal === "supervisor" && (
              <SupervisorModal row={row} onClose={() => setModal(null)} />
            )}
            {modal === "coordinator" && (
              <CoordinatorModal row={row} onClose={() => setModal(null)} />
            )}
            {modal === "admin" && (
              <AdminEditModal row={row} onClose={() => setModal(null)} />
            )}
            {modal === "base" && (
              <BaseAddressModal row={row} onClose={() => setModal(null)} />
            )}
          </>
        )}
      </SheetContent>
    </Sheet>
  );
}

function DetailBlock({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div>
      <div className="text-[11px] font-semibold uppercase tracking-wide text-muted-foreground">
        {label}
      </div>
      <div className="mt-1">{children}</div>
    </div>
  );
}

function FlagsPanel({ row }: { row: AdminTechnicianRow }) {
  if (!row.flags) return null;
  const items = PENDING_ORDER
    .filter((k) => !["geo_pending", "geo_failed", "geo_incomplete", "geo_valid"].includes(k))
    .filter((k) => (row.flags as any)[k]);
  const geoNote =
    row.geo_state === "pending" || row.geo_state === "failed" || row.geo_state === "incomplete"
      ? row.geo_state
      : null;
  if (items.length === 0 && !geoNote) {
    return <DetailBlock label="Pendências"><span className="text-emerald-700">Nenhuma pendência.</span></DetailBlock>;
  }
  return (
    <DetailBlock label="Pendências">
      <ul className="space-y-1 text-xs">
        {geoNote && (
          <li className="flex items-center gap-1 text-amber-700">
            <AlertTriangle className="h-3 w-3" /> GEO {geoNote}
          </li>
        )}
        {items.map((k) => (
          <li key={k} className="flex items-center gap-1 text-amber-700">
            <AlertTriangle className="h-3 w-3" /> {PENDING_LABELS[k]}
          </li>
        ))}
      </ul>
    </DetailBlock>
  );
}

function TechnicianAccessPanel({ technicianId }: { technicianId: string }) {
  const fn = useServerFn(getTechnicianAccessInfo);
  const q = useQuery<TechnicianAccessInfo>({
    queryKey: ["technician-access-info", technicianId],
    queryFn: () => fn({ data: { id: technicianId } }),
    staleTime: 30_000,
  });

  if (q.isLoading) {
    return (
      <DetailBlock label="Responsabilidade e acesso">
        <div className="flex items-center gap-2 text-xs text-muted-foreground">
          <Loader2 className="h-3 w-3 animate-spin" /> Carregando…
        </div>
      </DetailBlock>
    );
  }
  if (q.error) {
    return (
      <DetailBlock label="Responsabilidade e acesso">
        <div className="text-xs text-destructive">{(q.error as Error).message}</div>
      </DetailBlock>
    );
  }

  const resp = q.data?.responsible ?? null;
  const coord = q.data?.coordinator ?? null;
  const access = q.data?.access ?? [];

  return (
    <div className="space-y-3">
      <DetailBlock label="Supervisor responsável (oficial)">
        {resp ? (
          <div className="text-xs">
            <div className="font-medium">{resp.full_name || resp.email || resp.id}</div>
            <div className="text-muted-foreground">
              {resp.email || "—"} · {resp.role}
              {resp.status !== "active" ? ` · ${resp.status}` : ""}
            </div>
          </div>
        ) : (
          <span className="text-xs text-muted-foreground">Sem supervisor responsável.</span>
        )}
      </DetailBlock>
      <DetailBlock label="Coordenador responsável (oficial)">
        {coord ? (
          <div className="text-xs">
            <div className="font-medium">{coord.full_name || coord.email || coord.id}</div>
            <div className="text-muted-foreground">
              {coord.email || "—"} · {coord.role}
              {coord.status !== "active" ? ` · ${coord.status}` : ""}
            </div>
          </div>
        ) : (
          <span className="text-xs text-muted-foreground">Sem coordenador responsável.</span>
        )}
      </DetailBlock>
      <DetailBlock label={`Supervisores com acesso (${access.length})`}>
        {access.length === 0 ? (
          <span className="text-xs text-muted-foreground">
            Nenhum vínculo ativo em Gestão de Equipes.
          </span>
        ) : (
          <ul className="space-y-1 text-xs">
            {access.map((a) => (
              <li key={a.id} className="flex flex-col">
                <span className="font-medium">{a.full_name || a.email || a.id}</span>
                <span className="text-muted-foreground">
                  {a.email || "—"} · {a.role}
                  {a.status !== "active" ? ` · ${a.status}` : ""}
                </span>
              </li>
            ))}
          </ul>
        )}
      </DetailBlock>
    </div>
  );
}

/* ================== MODAIS ================== */

function ReasonField({
  value, onChange, disabled,
}: { value: string; onChange: (v: string) => void; disabled?: boolean }) {
  const len = value.trim().length;
  const valid = len >= 3 && len <= 500;
  return (
    <div className="space-y-1">
      <Label>Motivo (obrigatório, 3 a 500 caracteres)</Label>
      <Textarea
        rows={3}
        value={value}
        onChange={(e) => onChange(e.target.value.slice(0, 500))}
        disabled={disabled}
        placeholder="Justificativa desta alteração para auditoria"
      />
      <div className={`text-[11px] ${valid ? "text-muted-foreground" : "text-destructive"}`}>
        {len}/500 caracteres
      </div>
    </div>
  );
}

function useMutateAndRefresh<T>(fn: (v: T) => Promise<any>, onSuccess: () => void) {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: fn,
    onSuccess: () => {
      toast.success("Alteração registrada.");
      qc.invalidateQueries({ queryKey: ["admin-technicians"] });
      qc.invalidateQueries({ queryKey: ["technician-audit"] });
      qc.invalidateQueries({ queryKey: ["technician-access-info"] });
      onSuccess();
    },
    onError: (e: Error) => toast.error(e.message),
  });
}

function ActiveModal({ row, onClose }: { row: AdminTechnicianRow; onClose: () => void }) {
  const fn = useServerFn(setTechnicianActive);
  const [reason, setReason] = useState("");
  const target = !row.active;
  const mut = useMutateAndRefresh(
    (v: { id: string; active: boolean; reason: string }) => fn({ data: v }),
    onClose,
  );
  const canSubmit = reason.trim().length >= 3 && reason.trim().length <= 500 && !mut.isPending;
  return (
    <Dialog open onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{target ? "Ativar" : "Desativar"} técnico</DialogTitle>
          <DialogDescription>
            Alteração fica registrada em auditoria. Não afeta atendimentos históricos, rotas
            já calculadas nem snapshots.
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-3">
          <div className="text-sm">
            <div><span className="text-muted-foreground">Estado atual:</span> {row.active ? "Ativo" : "Inativo"}</div>
            <div><span className="text-muted-foreground">Novo estado:</span> <b>{target ? "Ativo" : "Inativo"}</b></div>
          </div>
          <ReasonField value={reason} onChange={setReason} disabled={mut.isPending} />
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={mut.isPending}>Cancelar</Button>
          <Button
            disabled={!canSubmit}
            onClick={() => mut.mutate({ id: row.id, active: target, reason: reason.trim() })}
          >
            {mut.isPending ? "Salvando…" : "Confirmar"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function SupervisorModal({ row, onClose }: { row: AdminTechnicianRow; onClose: () => void }) {
  const fn = useServerFn(setTechnicianSupervisor);
  const listSup = useServerFn(listEligibleSupervisors);
  const { data: eligible } = useQuery({
    queryKey: ["eligible-supervisors"],
    queryFn: () => listSup(),
    staleTime: 60_000,
  });
  const [reason, setReason] = useState("");
  const [value, setValue] = useState<string>(row.supervisor_profile_id ?? "__none__");
  const mut = useMutateAndRefresh(
    (v: { id: string; supervisor_profile_id: string | null; reason: string }) => fn({ data: v }),
    onClose,
  );
  const noChange = (row.supervisor_profile_id ?? null) === (value === "__none__" ? null : value);
  const canSubmit = !noChange && reason.trim().length >= 3 && !mut.isPending;
  return (
    <Dialog open onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Definir supervisor responsável</DialogTitle>
          <DialogDescription>
            Elegíveis: supervisão, coordenação, gerência e administradores ativos.
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-3">
          <div className="text-xs text-muted-foreground">
            Atual: {row.supervisor_profile_id ?? "sem supervisor"}
          </div>
          <Select value={value} onValueChange={setValue}>
            <SelectTrigger><SelectValue placeholder="Selecionar…" /></SelectTrigger>
            <SelectContent>
              <SelectItem value="__none__">— Sem supervisor —</SelectItem>
              {(eligible ?? []).map((p) => (
                <SelectItem key={p.id} value={p.id}>
                  {p.full_name || p.email} · {p.role}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          <ReasonField value={reason} onChange={setReason} disabled={mut.isPending} />
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={mut.isPending}>Cancelar</Button>
          <Button
            disabled={!canSubmit}
            onClick={() =>
              mut.mutate({
                id: row.id,
                supervisor_profile_id: value === "__none__" ? null : value,
                reason: reason.trim(),
              })
            }
          >
            {mut.isPending ? "Salvando…" : "Confirmar"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function CoordinatorModal({ row, onClose }: { row: AdminTechnicianRow; onClose: () => void }) {
  const fn = useServerFn(setTechnicianCoordinator);
  const listCo = useServerFn(listEligibleCoordinators);
  const { data: eligible } = useQuery({
    queryKey: ["eligible-coordinators"],
    queryFn: () => listCo(),
    staleTime: 60_000,
  });
  const [reason, setReason] = useState("");
  const [value, setValue] = useState<string>(row.coordinator_profile_id ?? "__none__");
  const mut = useMutateAndRefresh(
    (v: { id: string; coordinator_profile_id: string | null; reason: string }) => fn({ data: v }),
    onClose,
  );
  const noChange = (row.coordinator_profile_id ?? null) === (value === "__none__" ? null : value);
  const canSubmit = !noChange && reason.trim().length >= 3 && !mut.isPending;
  return (
    <Dialog open onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Definir coordenador responsável</DialogTitle>
          <DialogDescription>
            Elegíveis: coordenação, gerência e administradores ativos.
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-3">
          <div className="text-xs text-muted-foreground">
            Atual: {row.coordinator_profile_id ?? "sem coordenador"}
          </div>
          <Select value={value} onValueChange={setValue}>
            <SelectTrigger><SelectValue placeholder="Selecionar…" /></SelectTrigger>
            <SelectContent>
              <SelectItem value="__none__">— Sem coordenador —</SelectItem>
              {(eligible ?? []).map((p) => (
                <SelectItem key={p.id} value={p.id}>
                  {p.full_name || p.email} · {p.role}
                </SelectItem>
              ))}
            </SelectContent>
          </Select>
          <ReasonField value={reason} onChange={setReason} disabled={mut.isPending} />
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={mut.isPending}>Cancelar</Button>
          <Button
            disabled={!canSubmit}
            onClick={() =>
              mut.mutate({
                id: row.id,
                coordinator_profile_id: value === "__none__" ? null : value,
                reason: reason.trim(),
              })
            }
          >
            {mut.isPending ? "Salvando…" : "Confirmar"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function AdminEditModal({ row, onClose }: { row: AdminTechnicianRow; onClose: () => void }) {
  const fn = useServerFn(updateTechnicianAdmin);
  const listAreas = useServerFn(listOperationalAreas);
  const { data: areas } = useQuery({
    queryKey: ["areas-select"],
    queryFn: () => listAreas({ data: { status: "all" } }),
    staleTime: 5 * 60_000,
  });
  const [reason, setReason] = useState("");
  const [segmento, setSegmento] = useState(row.segmento ?? "");
  const [login, setLogin] = useState(row.login ?? "");
  const [notes, setNotes] = useState(row.notes ?? "");
  const [areaId, setAreaId] = useState<string>(row.operational_area_id ?? "__none__");
  const mut = useMutateAndRefresh(
    (v: any) => fn({ data: v }),
    onClose,
  );
  const changed =
    (segmento || "") !== (row.segmento ?? "") ||
    (login || "") !== (row.login ?? "") ||
    (notes || "") !== (row.notes ?? "") ||
    (areaId === "__none__" ? null : areaId) !== (row.operational_area_id ?? null);
  const canSubmit = changed && reason.trim().length >= 3 && !mut.isPending;
  return (
    <Dialog open onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle>Editar dados administrativos</DialogTitle>
          <DialogDescription>
            Endereço base é alterado em fluxo separado (Cadastro de Base) para preservar
            auditoria específica. Alterações aqui não recalculam rotas nem snapshots
            existentes.
          </DialogDescription>
        </DialogHeader>
        <div className="grid gap-3">
          <div className="space-y-1">
            <Label>Área operacional</Label>
            <Select value={areaId} onValueChange={setAreaId}>
              <SelectTrigger><SelectValue /></SelectTrigger>
              <SelectContent>
                <SelectItem value="__none__">— Sem área —</SelectItem>
                {(areas ?? []).map((a) => (
                  <SelectItem key={a.id} value={a.id}>
                    {a.name} ({a.city}/{a.state}) {a.active ? "" : "· inativa"}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <div className="grid grid-cols-2 gap-3">
            <div className="space-y-1">
              <Label>Segmento</Label>
              <Input value={segmento} onChange={(e) => setSegmento(e.target.value)} />
            </div>
            <div className="space-y-1">
              <Label>Login</Label>
              <Input value={login} onChange={(e) => setLogin(e.target.value)} />
            </div>
          </div>
          <div className="space-y-1">
            <Label>Observações</Label>
            <Textarea rows={3} value={notes} onChange={(e) => setNotes(e.target.value)} />
          </div>
          <ReasonField value={reason} onChange={setReason} disabled={mut.isPending} />
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={mut.isPending}>Cancelar</Button>
          <Button
            disabled={!canSubmit}
            onClick={() =>
              mut.mutate({
                id: row.id,
                operational_area_id: areaId === "__none__" ? null : areaId,
                segmento: segmento.trim() || null,
                login: login.trim() || null,
                notes: notes.trim() || null,
                reason: reason.trim(),
              })
            }
          >
            {mut.isPending ? "Salvando…" : "Confirmar"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

/* ================== AUDITORIA ================== */

function AuditPanel({ id }: { id: string }) {
  const fn = useServerFn(listTechnicianAudit);
  const { data, isLoading, error } = useQuery({
    queryKey: ["technician-audit", id],
    queryFn: () => fn({ data: { id, limit: 50 } }),
  });
  return (
    <div className="border-t pt-4">
      <div className="mb-2 flex items-center gap-2 text-[11px] font-semibold uppercase tracking-wide text-muted-foreground">
        <History className="h-3 w-3" /> Histórico administrativo
      </div>
      {isLoading && <div className="text-xs text-muted-foreground">Carregando histórico…</div>}
      {error && (
        <div className="text-xs text-destructive">
          {(error as Error).message.includes("permissão")
            ? "Seu perfil não tem acesso ao histórico administrativo."
            : (error as Error).message}
        </div>
      )}
      {!isLoading && !error && (data?.length ?? 0) === 0 && (
        <div className="text-xs text-muted-foreground">Nenhum registro.</div>
      )}
      {!isLoading && !error && data && data.length > 0 && (
        <ul className="space-y-2 text-xs">
          {data.map((r) => (
            <li key={r.id} className="rounded border p-2">
              <div className="flex justify-between">
                <span className="font-medium">{r.action}</span>
                <span className="text-muted-foreground">
                  {new Date(r.created_at).toLocaleString("pt-BR")}
                </span>
              </div>
              <div className="text-muted-foreground">
                {r.actor_full_name || r.actor_email || r.actor_user_id || "—"}
              </div>
              {r.details?.reason && (
                <div className="mt-1 whitespace-pre-wrap">
                  <span className="text-muted-foreground">Motivo:</span> {r.details.reason}
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

/* ================== ENDEREÇO BASE (ADMIN) ================== */

type AddrHit = {
  id: string;
  full_address: string;
  latitude: number | null;
  longitude: number | null;
  geocoding_status: string | null;
};

function BaseAddressModal({ row, onClose }: { row: AdminTechnicianRow; onClose: () => void }) {
  const fn = useServerFn(setTechnicianBaseAddressAdmin);
  const [reason, setReason] = useState("");
  const [query, setQuery] = useState("");
  const [hits, setHits] = useState<AddrHit[]>([]);
  const [searching, setSearching] = useState(false);
  const [targetId, setTargetId] = useState<string | null>(row.base_address_id ?? null);
  const [targetLabel, setTargetLabel] = useState<string>("");

  useEffect(() => {
    let cancelled = false;
    async function loadCurrent() {
      if (!row.base_address_id) {
        setTargetLabel("");
        return;
      }
      const { data } = await supabase
        .from("addresses")
        .select("full_address")
        .eq("id", row.base_address_id)
        .maybeSingle();
      if (!cancelled) setTargetLabel(data?.full_address || row.base_address_id);
    }
    loadCurrent();
    return () => { cancelled = true; };
  }, [row.base_address_id]);

  const mut = useMutateAndRefresh(
    (v: { id: string; address_id: string | null; reason: string }) => fn({ data: v }),
    onClose,
  );

  async function runSearch() {
    if (query.trim().length < 3) { setHits([]); return; }
    setSearching(true);
    const { data } = await supabase
      .from("addresses")
      .select("id, full_address, latitude, longitude, geocoding_status")
      .ilike("full_address", `%${query.trim()}%`)
      .limit(8);
    setHits((data as AddrHit[]) || []);
    setSearching(false);
  }

  const current = row.base_address_id ?? null;
  const target = targetId ?? null;
  const noChange = current === target;
  const canSubmit =
    !noChange && reason.trim().length >= 3 && reason.trim().length <= 500 && !mut.isPending;

  return (
    <Dialog open onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent className="max-w-lg">
        <DialogHeader>
          <DialogTitle>Alterar endereço base (administrativo)</DialogTitle>
          <DialogDescription>
            Alteração exclusivamente via RPC administrativa auditada. KM, rotas e snapshots
            já registrados <b>não são recalculados</b>. Endereço inalterado não gera UPDATE
            nem registro de auditoria.
          </DialogDescription>
        </DialogHeader>
        <div className="space-y-3">
          <div className="rounded-md border p-2 text-xs">
            <div className="text-muted-foreground">Endereço atual:</div>
            <div className="font-medium">{targetLabel || (current ? current : "— Sem endereço base —")}</div>
          </div>

          <div className="space-y-1">
            <Label>Buscar endereço existente</Label>
            <div className="flex gap-2">
              <Input
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                onKeyDown={(e) => e.key === "Enter" && runSearch()}
                placeholder="Trecho do endereço (mín. 3 caracteres)"
              />
              <Button variant="outline" onClick={runSearch} disabled={searching}>
                {searching ? "…" : "Buscar"}
              </Button>
            </div>
            {hits.length > 0 && (
              <div className="mt-2 max-h-48 overflow-y-auto rounded border">
                {hits.map((h) => {
                  const selected = h.id === target;
                  return (
                    <button
                      key={h.id}
                      type="button"
                      onClick={() => { setTargetId(h.id); setTargetLabel(h.full_address); }}
                      className={`block w-full px-2 py-1 text-left text-xs hover:bg-muted ${selected ? "bg-muted" : ""}`}
                    >
                      <div className="font-medium">{h.full_address}</div>
                      <div className="text-muted-foreground">
                        {h.latitude != null && h.longitude != null
                          ? `lat ${h.latitude}, lng ${h.longitude}`
                          : "sem coordenadas"} · {h.geocoding_status || "—"}
                      </div>
                    </button>
                  );
                })}
              </div>
            )}
          </div>

          <div className="flex items-center gap-2">
            <Button
              size="sm"
              variant="outline"
              disabled={current == null}
              onClick={() => { setTargetId(null); setTargetLabel(""); }}
            >
              Remover endereço base
            </Button>
            {targetId !== (row.base_address_id ?? null) && (
              <span className="text-[11px] text-muted-foreground">
                Novo alvo: {targetId ? (targetLabel || targetId) : "— Sem endereço —"}
              </span>
            )}
          </div>

          <ReasonField value={reason} onChange={setReason} disabled={mut.isPending} />

          {noChange && (
            <div className="rounded border border-amber-500/40 bg-amber-500/5 p-2 text-[11px] text-amber-700">
              Endereço inalterado — nenhuma gravação será feita.
            </div>
          )}
        </div>
        <DialogFooter>
          <Button variant="outline" onClick={onClose} disabled={mut.isPending}>Cancelar</Button>
          <Button
            disabled={!canSubmit}
            onClick={() => mut.mutate({ id: row.id, address_id: target, reason: reason.trim() })}
          >
            {mut.isPending ? "Salvando…" : "Confirmar alteração"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
