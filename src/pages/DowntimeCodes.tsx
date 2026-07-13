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
import { Switch } from "@/components/ui/switch";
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
import {
  listDowntimeCodes,
  createDowntimeCode,
  updateDowntimeCode,
  setDowntimeCodeActive,
  listDowntimeCodeAudit,
  canManageDowntimeCodes,
  type DowntimeCodeRow,
  type DowntimeClassification,
} from "@/lib/api/downtime-codes.functions";

const classificationLabel: Record<DowntimeClassification, string> = {
  productive: "Produtivo",
  unproductive: "Improdutivo",
  unclassified: "Sem classificação",
};

const classificationBadge: Record<DowntimeClassification, string> = {
  productive: "bg-emerald-600 hover:bg-emerald-600",
  unproductive: "bg-amber-600 hover:bg-amber-600",
  unclassified: "bg-muted text-muted-foreground hover:bg-muted",
};

const emptyForm = {
  id: "",
  code: "",
  description: "",
  classification: "unclassified" as DowntimeClassification,
  requires_cop: false,
  is_expurgo: false,
  notes: "",
  reason: "",
};

type FormState = typeof emptyForm;

export default function DowntimeCodesPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();

  const qc = useQueryClient();
  const listFn = useServerFn(listDowntimeCodes);
  const createFn = useServerFn(createDowntimeCode);
  const updateFn = useServerFn(updateDowntimeCode);
  const setActiveFn = useServerFn(setDowntimeCodeActive);
  const auditFn = useServerFn(listDowntimeCodeAudit);
  const canFn = useServerFn(canManageDowntimeCodes);

  const canQ = useQuery({
    queryKey: ["can-manage-downtime-codes", me?.id],
    queryFn: () => canFn(),
    enabled: !!me,
  });
  const canEdit = !!canQ.data?.allowed;

  const [filters, setFilters] = useState({
    q: "",
    code: "",
    classification: "all" as "all" | DowntimeClassification,
    requires_cop: "all" as "all" | "yes" | "no",
    is_expurgo: "all" as "all" | "yes" | "no",
    status: "all" as "all" | "active" | "inactive",
    only_unclassified: false,
  });

  const codesQ = useQuery({
    queryKey: ["downtime-codes", filters],
    queryFn: () => listFn({ data: filters }),
  });

  const [formOpen, setFormOpen] = useState(false);
  const [form, setForm] = useState<FormState>(emptyForm);
  const isEdit = !!form.id;

  const [confirmOpen, setConfirmOpen] = useState(false);
  const [confirmRow, setConfirmRow] = useState<DowntimeCodeRow | null>(null);
  const [confirmReason, setConfirmReason] = useState("");

  const [auditFor, setAuditFor] = useState<DowntimeCodeRow | null>(null);
  const auditQ = useQuery({
    queryKey: ["downtime-code-audit", auditFor?.id],
    queryFn: () => auditFn({ data: { id: auditFor!.id, limit: 100 } }),
    enabled: !!auditFor,
  });

  const openCreate = () => {
    setForm(emptyForm);
    setFormOpen(true);
  };
  const openEdit = (r: DowntimeCodeRow) => {
    setForm({
      id: r.id,
      code: r.code,
      description: r.description,
      classification: r.classification,
      requires_cop: r.requires_cop_validation,
      is_expurgo: r.is_expurgo,
      notes: r.notes ?? "",
      reason: "",
    });
    setFormOpen(true);
  };

  const original = useMemo(
    () => codesQ.data?.find((r) => r.id === form.id) ?? null,
    [codesQ.data, form.id],
  );

  const sensitiveChanged = useMemo(() => {
    if (!isEdit || !original) return false;
    return (
      original.classification !== form.classification ||
      original.requires_cop_validation !== form.requires_cop ||
      original.is_expurgo !== form.is_expurgo
    );
  }, [isEdit, original, form]);

  const saveMut = useMutation({
    mutationFn: async () => {
      const payload = {
        description: form.description.trim(),
        classification: form.classification,
        requires_cop: form.requires_cop,
        is_expurgo: form.is_expurgo,
        notes: form.notes.trim(),
        reason: form.reason.trim(),
      };
      if (!payload.description) throw new Error("Descrição é obrigatória.");
      if (isEdit) {
        if (sensitiveChanged && !payload.reason)
          throw new Error("Motivo é obrigatório para alterar classificação, COP ou expurgo.");
        return updateFn({ data: { id: form.id, ...payload } });
      }
      if (!/^[0-9]+$/.test(form.code.trim())) throw new Error("Código deve ser numérico.");
      if (!payload.reason) throw new Error("Motivo é obrigatório.");
      return createFn({ data: { code: form.code.trim(), ...payload } });
    },
    onSuccess: () => {
      toast.success(isEdit ? "Código atualizado." : "Código criado.");
      setFormOpen(false);
      qc.invalidateQueries({ queryKey: ["downtime-codes"] });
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
      toast.success(confirmRow?.active ? "Código inativado." : "Código ativado.");
      setConfirmOpen(false);
      setConfirmRow(null);
      setConfirmReason("");
      qc.invalidateQueries({ queryKey: ["downtime-codes"] });
    },
    onError: (err: Error) => toast.error(err.message),
  });

  if (!meLoading && !me) {
    navigate({ to: "/auth" });
    return null;
  }

  const rows = codesQ.data ?? [];

  return (
    <AppShell>
      <div className="mx-auto max-w-7xl space-y-6 p-4 md:p-6">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <h1 className="text-2xl font-semibold tracking-tight">Códigos de Baixa</h1>
            <p className="text-sm text-muted-foreground">
              Cadastro administrativo dos códigos de baixa. Alterações não afetam importação,
              consolidação, KM, rotas ou indicadores nesta etapa.
            </p>
          </div>
          <div className="flex gap-2">
            {canEdit && <Button onClick={openCreate}>Novo código</Button>}
          </div>
        </div>

        <Card>
          <CardHeader>
            <CardTitle>Filtros</CardTitle>
          </CardHeader>
          <CardContent>
            <div className="grid grid-cols-1 gap-3 md:grid-cols-4">
              <div>
                <Label>Código</Label>
                <Input
                  value={filters.code}
                  onChange={(e) => setFilters({ ...filters, code: e.target.value })}
                  placeholder="Ex.: 101"
                />
              </div>
              <div>
                <Label>Descrição</Label>
                <Input
                  value={filters.q}
                  onChange={(e) => setFilters({ ...filters, q: e.target.value })}
                  placeholder="Trecho da descrição"
                />
              </div>
              <div>
                <Label>Classificação</Label>
                <Select
                  value={filters.classification}
                  onValueChange={(v) => setFilters({ ...filters, classification: v as any })}
                >
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    <SelectItem value="all">Todas</SelectItem>
                    <SelectItem value="productive">Produtivo</SelectItem>
                    <SelectItem value="unproductive">Improdutivo</SelectItem>
                    <SelectItem value="unclassified">Sem classificação</SelectItem>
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
              <div>
                <Label>Validação COP</Label>
                <Select
                  value={filters.requires_cop}
                  onValueChange={(v) => setFilters({ ...filters, requires_cop: v as any })}
                >
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    <SelectItem value="all">Todos</SelectItem>
                    <SelectItem value="yes">Exige COP</SelectItem>
                    <SelectItem value="no">Não exige</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div>
                <Label>Expurgo</Label>
                <Select
                  value={filters.is_expurgo}
                  onValueChange={(v) => setFilters({ ...filters, is_expurgo: v as any })}
                >
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    <SelectItem value="all">Todos</SelectItem>
                    <SelectItem value="yes">É expurgo</SelectItem>
                    <SelectItem value="no">Não é expurgo</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div className="flex items-center gap-2 md:col-span-2 md:pt-5">
                <Switch
                  checked={filters.only_unclassified}
                  onCheckedChange={(v) => setFilters({ ...filters, only_unclassified: v })}
                />
                <Label className="cursor-pointer">Somente pendentes / sem classificação</Label>
              </div>
            </div>
          </CardContent>
        </Card>

        <Card>
          <CardContent className="p-0">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead className="w-24">Código</TableHead>
                  <TableHead>Descrição</TableHead>
                  <TableHead>Classificação</TableHead>
                  <TableHead>COP</TableHead>
                  <TableHead>Expurgo</TableHead>
                  <TableHead>Status</TableHead>
                  <TableHead>Observação</TableHead>
                  <TableHead>Atualizado</TableHead>
                  <TableHead className="text-right">Ações</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {codesQ.isLoading ? (
                  <TableRow><TableCell colSpan={9} className="p-6 text-center text-sm text-muted-foreground">Carregando…</TableCell></TableRow>
                ) : rows.length === 0 ? (
                  <TableRow><TableCell colSpan={9} className="p-6 text-center text-sm text-muted-foreground">Nenhum código encontrado.</TableCell></TableRow>
                ) : rows.map((r) => (
                  <TableRow key={r.id}>
                    <TableCell className="font-mono font-medium">{r.code}</TableCell>
                    <TableCell className="max-w-md truncate" title={r.description}>{r.description}</TableCell>
                    <TableCell>
                      <Badge className={classificationBadge[r.classification]}>
                        {classificationLabel[r.classification]}
                      </Badge>
                    </TableCell>
                    <TableCell>{r.requires_cop_validation ? <Badge>COP</Badge> : <span className="text-muted-foreground">—</span>}</TableCell>
                    <TableCell>{r.is_expurgo ? <Badge variant="destructive">Expurgo</Badge> : <span className="text-muted-foreground">—</span>}</TableCell>
                    <TableCell>
                      {r.active ? (
                        <Badge className="bg-emerald-600 hover:bg-emerald-600">Ativo</Badge>
                      ) : (
                        <Badge variant="secondary">Inativo</Badge>
                      )}
                    </TableCell>
                    <TableCell className="max-w-[200px] truncate text-xs text-muted-foreground" title={r.notes ?? ""}>{r.notes ?? "—"}</TableCell>
                    <TableCell className="text-xs text-muted-foreground">{new Date(r.updated_at).toLocaleDateString()}</TableCell>
                    <TableCell className="text-right">
                      <div className="flex justify-end gap-1">
                        <Button size="sm" variant="ghost" onClick={() => setAuditFor(r)}>Histórico</Button>
                        {canEdit && (
                          <>
                            <Button size="sm" variant="outline" onClick={() => openEdit(r)}>Editar</Button>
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
      </div>

      {/* Create/Edit dialog */}
      <Dialog open={formOpen} onOpenChange={setFormOpen}>
        <DialogContent className="max-w-2xl">
          <DialogHeader>
            <DialogTitle>{isEdit ? `Editar código ${form.code}` : "Novo código de baixa"}</DialogTitle>
            <DialogDescription>
              Código numérico é imutável após criação. Alterações em classificação, validação COP ou expurgo exigem motivo.
            </DialogDescription>
          </DialogHeader>
          <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
            <div>
              <Label>Código</Label>
              <Input
                value={form.code}
                disabled={isEdit}
                onChange={(e) => setForm({ ...form, code: e.target.value })}
                placeholder="Ex.: 409"
              />
            </div>
            <div>
              <Label>Classificação</Label>
              <Select
                value={form.classification}
                onValueChange={(v) => setForm({ ...form, classification: v as DowntimeClassification })}
              >
                <SelectTrigger><SelectValue /></SelectTrigger>
                <SelectContent>
                  <SelectItem value="productive">Produtivo</SelectItem>
                  <SelectItem value="unproductive">Improdutivo</SelectItem>
                  <SelectItem value="unclassified">Sem classificação</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="md:col-span-2">
              <Label>Descrição</Label>
              <Input value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} />
            </div>
            <label className="flex items-center gap-2 text-sm">
              <Switch checked={form.requires_cop} onCheckedChange={(v) => setForm({ ...form, requires_cop: v })} />
              Exige validação COP
            </label>
            <label className="flex items-center gap-2 text-sm">
              <Switch checked={form.is_expurgo} onCheckedChange={(v) => setForm({ ...form, is_expurgo: v })} />
              Marca como expurgo
            </label>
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
                      ? "Obrigatório ao alterar classificação, COP ou expurgo"
                      : "Opcional para ajuste de descrição/observação"
                    : "Descreva o motivo desta criação"
                }
              />
            </div>
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setFormOpen(false)}>Cancelar</Button>
            <Button disabled={saveMut.isPending} onClick={() => saveMut.mutate()}>
              {saveMut.isPending ? "Salvando…" : "Salvar"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Activate/Deactivate confirmation */}
      <Dialog open={confirmOpen} onOpenChange={setConfirmOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>
              {confirmRow?.active ? "Inativar código de baixa" : "Ativar código de baixa"}
            </DialogTitle>
            <DialogDescription>
              {confirmRow?.code} — {confirmRow?.description}
            </DialogDescription>
          </DialogHeader>
          <div>
            <Label>Motivo <span className="text-destructive">*</span></Label>
            <Textarea value={confirmReason} onChange={(e) => setConfirmReason(e.target.value)} />
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setConfirmOpen(false)}>Cancelar</Button>
            <Button
              disabled={activeMut.isPending}
              variant={confirmRow?.active ? "destructive" : "default"}
              onClick={() => activeMut.mutate()}
            >
              {activeMut.isPending ? "Aplicando…" : confirmRow?.active ? "Inativar" : "Ativar"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Audit history dialog */}
      <Dialog open={!!auditFor} onOpenChange={(v) => !v && setAuditFor(null)}>
        <DialogContent className="max-w-3xl">
          <DialogHeader>
            <DialogTitle>Histórico — código {auditFor?.code}</DialogTitle>
            <DialogDescription>{auditFor?.description}</DialogDescription>
          </DialogHeader>
          <div className="max-h-[60vh] space-y-3 overflow-y-auto">
            {auditQ.isLoading ? (
              <p className="text-sm text-muted-foreground">Carregando…</p>
            ) : (auditQ.data ?? []).length === 0 ? (
              <p className="text-sm text-muted-foreground">Sem registros de auditoria.</p>
            ) : (
              (auditQ.data ?? []).map((e) => (
                <div key={e.id} className="rounded-md border p-3 text-sm">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div className="font-medium">{e.action}</div>
                    <div className="text-xs text-muted-foreground">
                      {new Date(e.created_at).toLocaleString()} — {e.actor_full_name || e.actor_email || e.actor_user_id || "sistema"}
                    </div>
                  </div>
                  {e.details?.reason && (
                    <div className="mt-1 text-xs">
                      <span className="text-muted-foreground">Motivo:</span> {e.details.reason}
                    </div>
                  )}
                  {e.details?.changed_fields && (
                    <div className="mt-1 text-xs text-muted-foreground">
                      Alterados: {Array.isArray(e.details.changed_fields) ? e.details.changed_fields.join(", ") : String(e.details.changed_fields)}
                    </div>
                  )}
                  {(e.details?.before || e.details?.after) && (
                    <pre className="mt-2 max-h-40 overflow-auto rounded bg-muted p-2 text-xs">
{JSON.stringify({ before: e.details.before, after: e.details.after }, null, 2)}
                    </pre>
                  )}
                </div>
              ))
            )}
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setAuditFor(null)}>Fechar</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </AppShell>
  );
}
