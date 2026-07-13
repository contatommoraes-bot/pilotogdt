import { useMemo, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { Badge } from "@/components/ui/badge";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import {
  listServiceGroups,
  listServiceGroupOptions,
  createServiceGroup,
  updateServiceGroup,
  updateServiceGroupTipoOs,
  setServiceGroupActive,
  listServiceGroupAudit,
  canManageServiceGroups,
  listDistinctTipoOs,
  listUnmappedTipoOs,
  type ServiceGroupRow,
} from "@/lib/api/service-groups.functions";

const emptyForm = {
  id: "",
  tipo_os: "",
  grupo_os: "",
  segmento: "",
  notes: "",
  reason: "",
};
type FormState = typeof emptyForm;

export default function ServiceGroupsPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();
  const isAdmin = me?.status === "active" && me?.role === "admin";
  const qc = useQueryClient();

  const listFn = useServerFn(listServiceGroups);
  const optsFn = useServerFn(listServiceGroupOptions);
  const createFn = useServerFn(createServiceGroup);
  const updateFn = useServerFn(updateServiceGroup);
  const updateTipoFn = useServerFn(updateServiceGroupTipoOs);
  const setActiveFn = useServerFn(setServiceGroupActive);
  const auditFn = useServerFn(listServiceGroupAudit);
  const canFn = useServerFn(canManageServiceGroups);
  const distinctFn = useServerFn(listDistinctTipoOs);
  const unmappedFn = useServerFn(listUnmappedTipoOs);

  const canQ = useQuery({
    queryKey: ["can-manage-service-groups", me?.id],
    queryFn: () => canFn(),
    enabled: !!me,
  });
  const canEdit = !!canQ.data?.allowed;

  const [filters, setFilters] = useState({
    q: "",
    grupo: "all",
    segmento: "all",
    status: "all" as "all" | "active" | "inactive",
  });

  const optsQ = useQuery({ queryKey: ["service-group-opts"], queryFn: () => optsFn() });

  const listQ = useQuery({
    queryKey: ["service-groups", filters],
    queryFn: () =>
      listFn({
        data: {
          q: filters.q || undefined,
          grupo: filters.grupo !== "all" ? filters.grupo : undefined,
          segmento: filters.segmento !== "all" ? filters.segmento : undefined,
          status: filters.status,
        },
      }),
  });

  const distinctQ = useQuery({ queryKey: ["service-groups-distinct"], queryFn: () => distinctFn() });
  const unmappedQ = useQuery({ queryKey: ["service-groups-unmapped"], queryFn: () => unmappedFn() });

  const [formOpen, setFormOpen] = useState(false);
  const [form, setForm] = useState<FormState>(emptyForm);
  const isEdit = !!form.id;

  const [tipoOpen, setTipoOpen] = useState(false);
  const [tipoRow, setTipoRow] = useState<ServiceGroupRow | null>(null);
  const [tipoNew, setTipoNew] = useState("");
  const [tipoReason, setTipoReason] = useState("");

  const [confirmOpen, setConfirmOpen] = useState(false);
  const [confirmRow, setConfirmRow] = useState<ServiceGroupRow | null>(null);
  const [confirmReason, setConfirmReason] = useState("");

  const [auditFor, setAuditFor] = useState<ServiceGroupRow | null>(null);
  const auditQ = useQuery({
    queryKey: ["service-group-audit", auditFor?.id],
    queryFn: () => auditFn({ data: { id: auditFor!.id, limit: 100 } }),
    enabled: !!auditFor,
  });

  const original = useMemo(
    () => listQ.data?.find((r) => r.id === form.id) ?? null,
    [listQ.data, form.id],
  );

  const sensitiveChanged = useMemo(() => {
    if (!isEdit || !original) return false;
    return (
      original.grupo_os !== form.grupo_os.trim() ||
      (original.segmento ?? "") !== form.segmento.trim()
    );
  }, [isEdit, original, form]);

  const openCreate = (prefillTipoOs?: string) => {
    setForm({ ...emptyForm, tipo_os: prefillTipoOs ?? "" });
    setFormOpen(true);
  };
  const openEdit = (r: ServiceGroupRow) => {
    setForm({
      id: r.id,
      tipo_os: r.tipo_os,
      grupo_os: r.grupo_os,
      segmento: r.segmento ?? "",
      notes: r.notes ?? "",
      reason: "",
    });
    setFormOpen(true);
  };

  const saveMut = useMutation({
    mutationFn: async () => {
      const payload = {
        grupo_os: form.grupo_os.trim(),
        segmento: form.segmento.trim(),
        notes: form.notes.trim(),
        reason: form.reason.trim(),
      };
      if (!payload.grupo_os) throw new Error("Grupo OS é obrigatório.");
      if (isEdit) {
        if (sensitiveChanged && !payload.reason)
          throw new Error("Motivo é obrigatório para alterar Grupo OS ou Segmento.");
        return updateFn({ data: { id: form.id, ...payload } });
      }
      if (!form.tipo_os.trim()) throw new Error("Tipo OS é obrigatório.");
      if (!payload.reason) throw new Error("Motivo é obrigatório.");
      return createFn({ data: { tipo_os: form.tipo_os.trim(), ...payload } });
    },
    onSuccess: () => {
      toast.success(isEdit ? "Grupo atualizado." : "Grupo criado.");
      setFormOpen(false);
      qc.invalidateQueries({ queryKey: ["service-groups"] });
      qc.invalidateQueries({ queryKey: ["service-groups-unmapped"] });
      qc.invalidateQueries({ queryKey: ["service-group-opts"] });
    },
    onError: (err: Error) => toast.error(err.message),
  });

  const tipoMut = useMutation({
    mutationFn: async () => {
      if (!tipoRow) return;
      if (!tipoNew.trim()) throw new Error("Tipo OS é obrigatório.");
      if (!tipoReason.trim()) throw new Error("Motivo é obrigatório.");
      return updateTipoFn({ data: { id: tipoRow.id, tipo_os: tipoNew.trim(), reason: tipoReason.trim() } });
    },
    onSuccess: () => {
      toast.success("Tipo OS atualizado.");
      setTipoOpen(false);
      setTipoRow(null);
      setTipoNew("");
      setTipoReason("");
      qc.invalidateQueries({ queryKey: ["service-groups"] });
      qc.invalidateQueries({ queryKey: ["service-groups-unmapped"] });
    },
    onError: (err: Error) => toast.error(err.message),
  });

  const activeMut = useMutation({
    mutationFn: async () => {
      if (!confirmRow) return;
      if (!confirmReason.trim()) throw new Error("Motivo é obrigatório.");
      return setActiveFn({
        data: { id: confirmRow.id, active: !confirmRow.active, reason: confirmReason.trim() },
      });
    },
    onSuccess: () => {
      toast.success(confirmRow?.active ? "Grupo inativado." : "Grupo ativado.");
      setConfirmOpen(false);
      setConfirmRow(null);
      setConfirmReason("");
      qc.invalidateQueries({ queryKey: ["service-groups"] });
      qc.invalidateQueries({ queryKey: ["service-groups-unmapped"] });
    },
    onError: (err: Error) => toast.error(err.message),
  });

  if (!meLoading && !me) {
    navigate({ to: "/auth" });
    return null;
  }

  const rows = listQ.data ?? [];
  const distinctRows = distinctQ.data ?? [];
  const unmappedRows = unmappedQ.data ?? [];

  return (
    <AppShell>
      <div className="mx-auto max-w-7xl space-y-6 p-4 md:p-6">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <h1 className="text-2xl font-semibold tracking-tight">Grupos de OS</h1>
            <p className="text-sm text-muted-foreground">
              De/para entre Tipo OS (Connect) e Grupo OS do GDT. Cadastro administrativo — não altera
              importação, consolidação, KM, rotas ou indicadores.
            </p>
          </div>
          <div className="flex gap-2">
            {canEdit && <Button onClick={() => openCreate()}>Novo grupo</Button>}
          </div>
        </div>

        <Tabs defaultValue="list">
          <TabsList>
            <TabsTrigger value="list">De/para</TabsTrigger>
            <TabsTrigger value="unmapped">
              Sem grupo{unmappedRows.length > 0 && ` (${unmappedRows.length})`}
            </TabsTrigger>
            <TabsTrigger value="distinct">Tipos OS observados</TabsTrigger>
          </TabsList>

          <TabsContent value="list" className="space-y-4">
            <Card>
              <CardHeader>
                <CardTitle>Filtros</CardTitle>
              </CardHeader>
              <CardContent>
                <div className="grid grid-cols-1 gap-3 md:grid-cols-4">
                  <div>
                    <Label>Busca</Label>
                    <Input
                      value={filters.q}
                      onChange={(e) => setFilters({ ...filters, q: e.target.value })}
                      placeholder="Tipo OS, Grupo ou observação"
                    />
                  </div>
                  <div>
                    <Label>Grupo OS</Label>
                    <Select
                      value={filters.grupo}
                      onValueChange={(v) => setFilters({ ...filters, grupo: v })}
                    >
                      <SelectTrigger><SelectValue /></SelectTrigger>
                      <SelectContent>
                        <SelectItem value="all">Todos</SelectItem>
                        {(optsQ.data?.grupos ?? []).map((g) => (
                          <SelectItem key={g} value={g}>{g}</SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  </div>
                  <div>
                    <Label>Segmento</Label>
                    <Select
                      value={filters.segmento}
                      onValueChange={(v) => setFilters({ ...filters, segmento: v })}
                    >
                      <SelectTrigger><SelectValue /></SelectTrigger>
                      <SelectContent>
                        <SelectItem value="all">Todos</SelectItem>
                        {(optsQ.data?.segmentos ?? []).map((s) => (
                          <SelectItem key={s} value={s}>{s}</SelectItem>
                        ))}
                      </SelectContent>
                    </Select>
                  </div>
                  <div>
                    <Label>Status</Label>
                    <Select
                      value={filters.status}
                      onValueChange={(v) => setFilters({ ...filters, status: v as any })}
                    >
                      <SelectTrigger><SelectValue /></SelectTrigger>
                      <SelectContent>
                        <SelectItem value="all">Todos</SelectItem>
                        <SelectItem value="active">Ativos</SelectItem>
                        <SelectItem value="inactive">Inativos</SelectItem>
                      </SelectContent>
                    </Select>
                  </div>
                </div>
              </CardContent>
            </Card>

            <Card>
              <CardContent className="p-0">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead>Tipo OS</TableHead>
                      <TableHead>Grupo OS</TableHead>
                      <TableHead>Segmento</TableHead>
                      <TableHead>Status</TableHead>
                      <TableHead>Observação</TableHead>
                      <TableHead>Atualizado</TableHead>
                      <TableHead className="text-right">Ações</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {listQ.isLoading ? (
                      <TableRow><TableCell colSpan={7} className="p-6 text-center text-sm text-muted-foreground">Carregando…</TableCell></TableRow>
                    ) : rows.length === 0 ? (
                      <TableRow><TableCell colSpan={7} className="p-6 text-center text-sm text-muted-foreground">Nenhum grupo encontrado.</TableCell></TableRow>
                    ) : rows.map((r) => (
                      <TableRow key={r.id}>
                        <TableCell className="font-mono font-medium">{r.tipo_os}</TableCell>
                        <TableCell>{r.grupo_os}</TableCell>
                        <TableCell>{r.segmento ?? <span className="text-muted-foreground">—</span>}</TableCell>
                        <TableCell>
                          {r.active ? (
                            <Badge className="bg-emerald-600 hover:bg-emerald-600">Ativo</Badge>
                          ) : (
                            <Badge variant="secondary">Inativo</Badge>
                          )}
                        </TableCell>
                        <TableCell className="max-w-[260px] truncate text-xs text-muted-foreground" title={r.notes ?? ""}>{r.notes ?? "—"}</TableCell>
                        <TableCell className="text-xs text-muted-foreground">{new Date(r.updated_at).toLocaleDateString()}</TableCell>
                        <TableCell className="text-right">
                          <div className="flex justify-end gap-1">
                            <Button size="sm" variant="ghost" onClick={() => setAuditFor(r)}>Histórico</Button>
                            {canEdit && (
                              <>
                                <Button size="sm" variant="outline" onClick={() => openEdit(r)}>Editar</Button>
                                {isAdmin && (
                                  <Button
                                    size="sm"
                                    variant="outline"
                                    onClick={() => {
                                      setTipoRow(r);
                                      setTipoNew(r.tipo_os);
                                      setTipoReason("");
                                      setTipoOpen(true);
                                    }}
                                  >
                                    Tipo OS
                                  </Button>
                                )}
                                <Button
                                  size="sm"
                                  variant={r.active ? "destructive" : "default"}
                                  onClick={() => {
                                    setConfirmRow(r);
                                    setConfirmReason("");
                                    setConfirmOpen(true);
                                  }}
                                >
                                  {r.active ? "Inativar" : "Ativar"}
                                </Button>
                              </>
                            )}
                          </div>
                        </TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </CardContent>
            </Card>
          </TabsContent>

          <TabsContent value="unmapped">
            <Card>
              <CardHeader>
                <CardTitle>Tipos OS sem grupo</CardTitle>
              </CardHeader>
              <CardContent className="p-0">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead>Tipo OS</TableHead>
                      <TableHead className="text-right">Ocorrências</TableHead>
                      <TableHead className="text-right">Ação</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {unmappedQ.isLoading ? (
                      <TableRow><TableCell colSpan={3} className="p-6 text-center text-sm text-muted-foreground">Carregando…</TableCell></TableRow>
                    ) : unmappedRows.length === 0 ? (
                      <TableRow><TableCell colSpan={3} className="p-6 text-center text-sm text-muted-foreground">Todos os Tipos OS estão mapeados.</TableCell></TableRow>
                    ) : unmappedRows.map((r) => (
                      <TableRow key={r.tipo_os}>
                        <TableCell className="font-mono">{r.tipo_os}</TableCell>
                        <TableCell className="text-right tabular-nums">{r.occurrences}</TableCell>
                        <TableCell className="text-right">
                          {canEdit && (
                            <Button size="sm" onClick={() => openCreate(r.tipo_os)}>Cadastrar de/para</Button>
                          )}
                        </TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </CardContent>
            </Card>
          </TabsContent>

          <TabsContent value="distinct">
            <Card>
              <CardHeader>
                <CardTitle>Tipos OS observados em importações</CardTitle>
              </CardHeader>
              <CardContent className="p-0">
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead>Tipo OS</TableHead>
                      <TableHead className="text-right">Ocorrências</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {distinctQ.isLoading ? (
                      <TableRow><TableCell colSpan={2} className="p-6 text-center text-sm text-muted-foreground">Carregando…</TableCell></TableRow>
                    ) : distinctRows.length === 0 ? (
                      <TableRow><TableCell colSpan={2} className="p-6 text-center text-sm text-muted-foreground">Nenhum Tipo OS registrado ainda.</TableCell></TableRow>
                    ) : distinctRows.map((r) => (
                      <TableRow key={r.tipo_os}>
                        <TableCell className="font-mono">{r.tipo_os}</TableCell>
                        <TableCell className="text-right tabular-nums">{r.occurrences}</TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </CardContent>
            </Card>
          </TabsContent>
        </Tabs>
      </div>

      {/* Create / Edit dialog */}
      <Dialog open={formOpen} onOpenChange={setFormOpen}>
        <DialogContent className="max-w-2xl">
          <DialogHeader>
            <DialogTitle>{isEdit ? `Editar grupo ${form.tipo_os}` : "Novo grupo de OS"}</DialogTitle>
            <DialogDescription>
              Tipo OS é imutável nesta tela; alterar exige perfil Admin e motivo. Alterações em Grupo OS ou Segmento exigem motivo.
            </DialogDescription>
          </DialogHeader>
          <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
            <div>
              <Label>Tipo OS</Label>
              <Input
                value={form.tipo_os}
                disabled={isEdit}
                onChange={(e) => setForm({ ...form, tipo_os: e.target.value.toUpperCase() })}
                placeholder="Ex.: ADESAO"
              />
            </div>
            <div>
              <Label>Grupo OS</Label>
              <Input
                value={form.grupo_os}
                onChange={(e) => setForm({ ...form, grupo_os: e.target.value })}
                placeholder="Ex.: ADESÃO"
              />
            </div>
            <div>
              <Label>Segmento</Label>
              <Input
                value={form.segmento}
                onChange={(e) => setForm({ ...form, segmento: e.target.value })}
                placeholder="Opcional"
              />
            </div>
            <div className="md:col-span-2">
              <Label>Observação</Label>
              <Textarea value={form.notes} onChange={(e) => setForm({ ...form, notes: e.target.value })} />
            </div>
            <div className="md:col-span-2">
              <Label>
                Motivo {(!isEdit || sensitiveChanged) && <span className="text-destructive">*</span>}
              </Label>
              <Textarea
                value={form.reason}
                onChange={(e) => setForm({ ...form, reason: e.target.value })}
                placeholder={
                  isEdit
                    ? sensitiveChanged
                      ? "Obrigatório ao alterar Grupo OS ou Segmento"
                      : "Opcional para ajuste de observação"
                    : "Descreva o motivo desta criação"
                }
              />
            </div>
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setFormOpen(false)}>Cancelar</Button>
            <Button onClick={() => saveMut.mutate()} disabled={saveMut.isPending}>
              {saveMut.isPending ? "Salvando…" : isEdit ? "Salvar" : "Criar"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Change Tipo OS (Admin only) */}
      <Dialog open={tipoOpen} onOpenChange={setTipoOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Alterar Tipo OS</DialogTitle>
            <DialogDescription>
              Apenas Admin. Alteração é auditada.
              {tipoRow && <> Atual: <span className="font-mono">{tipoRow.tipo_os}</span></>}
            </DialogDescription>
          </DialogHeader>
          <div className="space-y-3">
            <div>
              <Label>Novo Tipo OS</Label>
              <Input value={tipoNew} onChange={(e) => setTipoNew(e.target.value.toUpperCase())} />
            </div>
            <div>
              <Label>Motivo <span className="text-destructive">*</span></Label>
              <Textarea value={tipoReason} onChange={(e) => setTipoReason(e.target.value)} />
            </div>
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setTipoOpen(false)}>Cancelar</Button>
            <Button onClick={() => tipoMut.mutate()} disabled={tipoMut.isPending}>
              {tipoMut.isPending ? "Salvando…" : "Alterar"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Activate / Deactivate */}
      <Dialog open={confirmOpen} onOpenChange={setConfirmOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{confirmRow?.active ? "Inativar grupo" : "Ativar grupo"}</DialogTitle>
            <DialogDescription>
              {confirmRow && <>Tipo OS <span className="font-mono">{confirmRow.tipo_os}</span> — Grupo {confirmRow.grupo_os}.</>}
            </DialogDescription>
          </DialogHeader>
          <div>
            <Label>Motivo <span className="text-destructive">*</span></Label>
            <Textarea value={confirmReason} onChange={(e) => setConfirmReason(e.target.value)} />
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setConfirmOpen(false)}>Cancelar</Button>
            <Button onClick={() => activeMut.mutate()} disabled={activeMut.isPending}>
              {activeMut.isPending ? "Salvando…" : confirmRow?.active ? "Inativar" : "Ativar"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Audit history */}
      <Dialog open={!!auditFor} onOpenChange={(o) => !o && setAuditFor(null)}>
        <DialogContent className="max-w-3xl">
          <DialogHeader>
            <DialogTitle>Histórico — {auditFor?.tipo_os}</DialogTitle>
          </DialogHeader>
          <div className="max-h-[60vh] space-y-2 overflow-auto">
            {auditQ.isLoading ? (
              <p className="text-sm text-muted-foreground">Carregando…</p>
            ) : (auditQ.data ?? []).length === 0 ? (
              <p className="text-sm text-muted-foreground">Sem registros.</p>
            ) : (
              (auditQ.data ?? []).map((e) => (
                <div key={e.id} className="rounded border p-3 text-xs">
                  <div className="flex items-center justify-between">
                    <div className="font-medium">{e.action}</div>
                    <div className="text-muted-foreground">{new Date(e.created_at).toLocaleString()}</div>
                  </div>
                  <div className="text-muted-foreground">
                    Por: {e.actor_full_name || e.actor_email || e.actor_user_id || "—"}
                  </div>
                  <pre className="mt-2 whitespace-pre-wrap break-all text-[11px]">
                    {JSON.stringify(e.details, null, 2)}
                  </pre>
                </div>
              ))
            )}
          </div>
        </DialogContent>
      </Dialog>
    </AppShell>
  );
}
