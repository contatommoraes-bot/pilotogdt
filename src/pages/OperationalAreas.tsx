import { useMemo, useState } from "react";
import { useNavigate } from "@tanstack/react-router";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { AppShell } from "@/components/AppShell";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { can } from "@/lib/permissions";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { Badge } from "@/components/ui/badge";
import { Checkbox } from "@/components/ui/checkbox";
import { Card, CardContent, CardHeader, CardTitle, CardDescription } from "@/components/ui/card";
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
  listOperationalAreas,
  createOperationalArea,
  updateOperationalArea,
  setOperationalAreaActive,
  testCoordinate,
  listOperationalAreaAudit,
  type OperationalAreaRow,
} from "@/lib/api/operational-areas.functions";

const emptyForm = {
  id: "",
  name: "",
  city: "",
  state: "PA",
  lat_min: "" as string,
  lat_max: "" as string,
  lng_min: "" as string,
  lng_max: "" as string,
  reason: "",
};

type FormState = typeof emptyForm;

function parseNum(v: string): number {
  const n = Number(v.replace(",", "."));
  return Number.isNaN(n) ? NaN : n;
}

export default function OperationalAreasPage() {
  const navigate = useNavigate();
  const { data: me, isLoading: meLoading } = useCurrentProfile();
  const canEdit = can(me, "manage_operational_areas");
  const isAdmin = me?.role === "admin" && me.status === "active";

  const [filters, setFilters] = useState({ city: "", state: "", status: "all" as "all" | "active" | "inactive", q: "" });

  const qc = useQueryClient();
  const listFn = useServerFn(listOperationalAreas);
  const createFn = useServerFn(createOperationalArea);
  const updateFn = useServerFn(updateOperationalArea);
  const setActiveFn = useServerFn(setOperationalAreaActive);
  const testFn = useServerFn(testCoordinate);
  const auditFn = useServerFn(listOperationalAreaAudit);

  const areasQ = useQuery({
    queryKey: ["operational-areas", filters],
    queryFn: () => listFn({ data: filters }),
  });

  const [formOpen, setFormOpen] = useState(false);
  const [form, setForm] = useState<FormState>(emptyForm);
  const isEdit = !!form.id;

  const [confirmOpen, setConfirmOpen] = useState(false);
  const [confirmArea, setConfirmArea] = useState<OperationalAreaRow | null>(null);
  const [confirmReason, setConfirmReason] = useState("");
  const [confirmForce, setConfirmForce] = useState(false);

  const [testerOpen, setTesterOpen] = useState(false);
  const [testForm, setTestForm] = useState({ city: "", state: "PA", lat: "", lng: "" });
  const [testResult, setTestResult] = useState<null | Awaited<ReturnType<typeof testFn>>>(null);
  const [testError, setTestError] = useState<string | null>(null);

  const [auditFor, setAuditFor] = useState<OperationalAreaRow | null>(null);
  const auditQ = useQuery({
    queryKey: ["operational-area-audit", auditFor?.id],
    queryFn: () => auditFn({ data: { id: auditFor!.id, limit: 100 } }),
    enabled: !!auditFor,
  });

  const openCreate = () => {
    setForm(emptyForm);
    setFormOpen(true);
  };
  const openEdit = (a: OperationalAreaRow) => {
    setForm({
      id: a.id,
      name: a.name,
      city: a.city,
      state: a.state,
      lat_min: String(a.lat_min),
      lat_max: String(a.lat_max),
      lng_min: String(a.lng_min),
      lng_max: String(a.lng_max),
      reason: "",
    });
    setFormOpen(true);
  };

  const saveMut = useMutation({
    mutationFn: async () => {
      const payload = {
        name: form.name.trim(),
        city: form.city.trim(),
        state: form.state.trim(),
        lat_min: parseNum(form.lat_min),
        lat_max: parseNum(form.lat_max),
        lng_min: parseNum(form.lng_min),
        lng_max: parseNum(form.lng_max),
        reason: form.reason.trim(),
      };
      if ([payload.lat_min, payload.lat_max, payload.lng_min, payload.lng_max].some(Number.isNaN))
        throw new Error("Coordenadas inválidas.");
      if (payload.lat_min >= payload.lat_max) throw new Error("lat_min deve ser menor que lat_max.");
      if (payload.lng_min >= payload.lng_max) throw new Error("lng_min deve ser menor que lng_max.");
      if (isEdit) {
        return updateFn({ data: { id: form.id, ...payload } });
      }
      if (!payload.reason) throw new Error("Motivo é obrigatório.");
      return createFn({ data: payload });
    },
    onSuccess: () => {
      toast.success(isEdit ? "Área atualizada." : "Área criada.");
      setFormOpen(false);
      qc.invalidateQueries({ queryKey: ["operational-areas"] });
    },
    onError: (err: Error) => toast.error(err.message),
  });

  const activeMut = useMutation({
    mutationFn: async () => {
      if (!confirmArea) return;
      if (!confirmReason.trim()) throw new Error("Motivo é obrigatório.");
      return setActiveFn({
        data: {
          id: confirmArea.id,
          active: !confirmArea.active,
          reason: confirmReason.trim(),
          force: confirmForce,
        },
      });
    },
    onSuccess: () => {
      toast.success(confirmArea?.active ? "Área inativada." : "Área ativada.");
      setConfirmOpen(false);
      setConfirmArea(null);
      setConfirmReason("");
      setConfirmForce(false);
      qc.invalidateQueries({ queryKey: ["operational-areas"] });
    },
    onError: (err: Error) => toast.error(err.message),
  });

  const runTest = async () => {
    setTestError(null);
    setTestResult(null);
    try {
      const res = await testFn({
        data: {
          city: testForm.city.trim(),
          state: testForm.state.trim(),
          lat: parseNum(testForm.lat),
          lng: parseNum(testForm.lng),
        },
      });
      setTestResult(res);
    } catch (e: any) {
      setTestError(e.message);
    }
  };

  const filtered = areasQ.data ?? [];
  const sensitiveChanged = useMemo(() => {
    if (!isEdit) return true;
    const original = areasQ.data?.find((a) => a.id === form.id);
    if (!original) return true;
    return (
      original.city !== form.city.trim().toUpperCase() ||
      original.state !== form.state.trim().toUpperCase() ||
      String(original.lat_min) !== form.lat_min ||
      String(original.lat_max) !== form.lat_max ||
      String(original.lng_min) !== form.lng_min ||
      String(original.lng_max) !== form.lng_max
    );
  }, [isEdit, form, areasQ.data]);

  if (!meLoading && !me) {
    navigate({ to: "/auth" });
    return null;
  }

  return (
    <AppShell>
      <div className="mx-auto max-w-7xl space-y-6 p-4 md:p-6">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <h1 className="text-2xl font-semibold tracking-tight">Áreas Operacionais</h1>
            <p className="text-sm text-muted-foreground">
              Consulte e mantenha as caixas geográficas usadas pela validação de coordenadas por cidade/UF.
            </p>
          </div>
          <div className="flex gap-2">
            <Button variant="outline" onClick={() => setTesterOpen(true)}>
              Testar coordenada
            </Button>
            {canEdit && <Button onClick={openCreate}>Nova área</Button>}
          </div>
        </div>

        <Card>
          <CardHeader>
            <CardTitle>Filtros</CardTitle>
          </CardHeader>
          <CardContent>
            <div className="grid grid-cols-1 gap-3 md:grid-cols-4">
              <div>
                <Label>Nome</Label>
                <Input
                  value={filters.q}
                  onChange={(e) => setFilters({ ...filters, q: e.target.value })}
                  placeholder="Ex.: Grande Belém"
                />
              </div>
              <div>
                <Label>Cidade</Label>
                <Input
                  value={filters.city}
                  onChange={(e) => setFilters({ ...filters, city: e.target.value })}
                  placeholder="Ex.: BELEM"
                />
              </div>
              <div>
                <Label>UF</Label>
                <Input
                  value={filters.state}
                  onChange={(e) => setFilters({ ...filters, state: e.target.value })}
                  placeholder="Ex.: PA"
                />
              </div>
              <div>
                <Label>Status</Label>
                <Select
                  value={filters.status}
                  onValueChange={(v) => setFilters({ ...filters, status: v as any })}
                >
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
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
                  <TableHead>Nome</TableHead>
                  <TableHead>Cidade</TableHead>
                  <TableHead>UF</TableHead>
                  <TableHead>Lat mín</TableHead>
                  <TableHead>Lat máx</TableHead>
                  <TableHead>Lng mín</TableHead>
                  <TableHead>Lng máx</TableHead>
                  <TableHead>Status</TableHead>
                  <TableHead>Criado</TableHead>
                  <TableHead>Atualizado</TableHead>
                  <TableHead className="text-right">Ações</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {areasQ.isLoading ? (
                  <TableRow><TableCell colSpan={11} className="p-6 text-center text-sm text-muted-foreground">Carregando…</TableCell></TableRow>
                ) : filtered.length === 0 ? (
                  <TableRow><TableCell colSpan={11} className="p-6 text-center text-sm text-muted-foreground">Nenhuma área encontrada.</TableCell></TableRow>
                ) : filtered.map((a) => (
                  <TableRow key={a.id}>
                    <TableCell className="font-medium">{a.name}</TableCell>
                    <TableCell>{a.city}</TableCell>
                    <TableCell>{a.state}</TableCell>
                    <TableCell className="font-mono text-xs">{a.lat_min}</TableCell>
                    <TableCell className="font-mono text-xs">{a.lat_max}</TableCell>
                    <TableCell className="font-mono text-xs">{a.lng_min}</TableCell>
                    <TableCell className="font-mono text-xs">{a.lng_max}</TableCell>
                    <TableCell>
                      {a.active ? (
                        <Badge className="bg-emerald-600 hover:bg-emerald-600">Ativo</Badge>
                      ) : (
                        <Badge variant="secondary">Inativo</Badge>
                      )}
                    </TableCell>
                    <TableCell className="text-xs text-muted-foreground">{new Date(a.created_at).toLocaleDateString()}</TableCell>
                    <TableCell className="text-xs text-muted-foreground">{new Date(a.updated_at).toLocaleDateString()}</TableCell>
                    <TableCell className="text-right">
                      <div className="flex justify-end gap-1">
                        <Button size="sm" variant="ghost" onClick={() => setAuditFor(a)}>Histórico</Button>
                        {canEdit && (
                          <>
                            <Button size="sm" variant="outline" onClick={() => openEdit(a)}>Editar</Button>
                            <Button
                              size="sm"
                              variant={a.active ? "destructive" : "default"}
                              onClick={() => {
                                setConfirmArea(a);
                                setConfirmReason("");
                                setConfirmForce(false);
                                setConfirmOpen(true);
                              }}
                            >
                              {a.active ? "Inativar" : "Ativar"}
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

      {/* Create/Edit form dialog */}
      <Dialog open={formOpen} onOpenChange={setFormOpen}>
        <DialogContent className="max-w-2xl">
          <DialogHeader>
            <DialogTitle>{isEdit ? "Editar área operacional" : "Nova área operacional"}</DialogTitle>
            <DialogDescription>
              Uma cidade/UF só pode ter uma área ativa. Campos sensíveis exigem motivo.
            </DialogDescription>
          </DialogHeader>
          <div className="grid grid-cols-1 gap-3 md:grid-cols-2">
            <div className="md:col-span-2">
              <Label>Nome</Label>
              <Input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} />
            </div>
            <div>
              <Label>Cidade</Label>
              <Input value={form.city} onChange={(e) => setForm({ ...form, city: e.target.value.toUpperCase() })} />
            </div>
            <div>
              <Label>UF</Label>
              <Input value={form.state} maxLength={2} onChange={(e) => setForm({ ...form, state: e.target.value.toUpperCase() })} />
            </div>
            <div>
              <Label>Lat mín</Label>
              <Input value={form.lat_min} onChange={(e) => setForm({ ...form, lat_min: e.target.value })} />
            </div>
            <div>
              <Label>Lat máx</Label>
              <Input value={form.lat_max} onChange={(e) => setForm({ ...form, lat_max: e.target.value })} />
            </div>
            <div>
              <Label>Lng mín</Label>
              <Input value={form.lng_min} onChange={(e) => setForm({ ...form, lng_min: e.target.value })} />
            </div>
            <div>
              <Label>Lng máx</Label>
              <Input value={form.lng_max} onChange={(e) => setForm({ ...form, lng_max: e.target.value })} />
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
                      ? "Obrigatório ao alterar limites, cidade, UF ou status"
                      : "Opcional para ajustes de nome"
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
              {confirmArea?.active ? "Inativar área operacional" : "Ativar área operacional"}
            </DialogTitle>
            <DialogDescription>
              {confirmArea?.name} — {confirmArea?.city}/{confirmArea?.state}
            </DialogDescription>
          </DialogHeader>
          <div className="space-y-3">
            <div>
              <Label>Motivo <span className="text-destructive">*</span></Label>
              <Textarea value={confirmReason} onChange={(e) => setConfirmReason(e.target.value)} />
            </div>
            {confirmArea?.active && isAdmin && (
              <label className="flex items-center gap-2 text-sm">
                <Checkbox
                  checked={confirmForce}
                  onCheckedChange={(v) => setConfirmForce(!!v)}
                />
                Forçar inativação mesmo com endereços na cidade sem outra área ativa (somente Admin)
              </label>
            )}
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setConfirmOpen(false)}>Cancelar</Button>
            <Button
              disabled={activeMut.isPending}
              variant={confirmArea?.active ? "destructive" : "default"}
              onClick={() => activeMut.mutate()}
            >
              {activeMut.isPending ? "Aplicando…" : confirmArea?.active ? "Inativar" : "Ativar"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Coordinate tester */}
      <Dialog open={testerOpen} onOpenChange={setTesterOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Testar coordenada</DialogTitle>
            <DialogDescription>Verifica se uma coordenada cai dentro da área operacional ativa para a cidade/UF.</DialogDescription>
          </DialogHeader>
          <div className="grid grid-cols-2 gap-3">
            <div className="col-span-2">
              <Label>Cidade</Label>
              <Input value={testForm.city} onChange={(e) => setTestForm({ ...testForm, city: e.target.value.toUpperCase() })} />
            </div>
            <div>
              <Label>UF</Label>
              <Input value={testForm.state} maxLength={2} onChange={(e) => setTestForm({ ...testForm, state: e.target.value.toUpperCase() })} />
            </div>
            <div />
            <div>
              <Label>Latitude</Label>
              <Input value={testForm.lat} onChange={(e) => setTestForm({ ...testForm, lat: e.target.value })} />
            </div>
            <div>
              <Label>Longitude</Label>
              <Input value={testForm.lng} onChange={(e) => setTestForm({ ...testForm, lng: e.target.value })} />
            </div>
          </div>
          {testResult && (
            <div className="rounded-md border p-3 text-sm">
              {testResult.status === "inside" && (
                <div className="text-emerald-600">
                  ✅ Coordenada dentro da área <strong>{testResult.area.name}</strong>.
                </div>
              )}
              {testResult.status === "outside" && (
                <div className="text-amber-600">
                  ⚠️ Coordenada fora da área <strong>{testResult.area.name}</strong> ({testResult.area.city}/{testResult.area.state}).
                </div>
              )}
              {testResult.status === "no_area" && (
                <div className="text-destructive">
                  ❌ Nenhuma área operacional ativa cadastrada para essa cidade/UF.
                </div>
              )}
            </div>
          )}
          {testError && <div className="text-sm text-destructive">{testError}</div>}
          <DialogFooter>
            <Button variant="ghost" onClick={() => setTesterOpen(false)}>Fechar</Button>
            <Button onClick={runTest}>Testar</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      {/* Audit history */}
      <Dialog open={!!auditFor} onOpenChange={(o) => !o && setAuditFor(null)}>
        <DialogContent className="max-w-3xl">
          <DialogHeader>
            <DialogTitle>Histórico — {auditFor?.name}</DialogTitle>
            <DialogDescription>{auditFor?.city}/{auditFor?.state}</DialogDescription>
          </DialogHeader>
          <div className="max-h-[60vh] space-y-2 overflow-y-auto">
            {auditQ.isLoading && <div className="text-sm text-muted-foreground">Carregando…</div>}
            {auditQ.data?.length === 0 && (
              <div className="text-sm text-muted-foreground">Sem eventos registrados.</div>
            )}
            {auditQ.data?.map((e) => (
              <div key={e.id} className="rounded-md border p-3 text-sm">
                <div className="flex items-center justify-between gap-2">
                  <div>
                    <div className="font-medium">{e.action}</div>
                    <div className="text-xs text-muted-foreground">
                      {e.actor_full_name || e.actor_email || e.actor_user_id || "—"} · {new Date(e.created_at).toLocaleString()}
                    </div>
                  </div>
                </div>
                {e.details?.reason && (
                  <div className="mt-2 text-sm"><strong>Motivo:</strong> {String(e.details.reason)}</div>
                )}
                {e.details && (e.details.before || e.details.after || e.details.changed_fields) && (
                  <pre className="mt-2 overflow-x-auto rounded bg-muted p-2 text-[11px]">
{JSON.stringify(
  { changed: e.details.changed_fields, before: e.details.before, after: e.details.after, forced: e.details.forced },
  null,
  2,
)}
                  </pre>
                )}
              </div>
            ))}
          </div>
          <DialogFooter>
            <Button variant="ghost" onClick={() => setAuditFor(null)}>Fechar</Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </AppShell>
  );
}
