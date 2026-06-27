import { useEffect, useMemo, useState } from "react";
import { useServerFn } from "@tanstack/react-start";

import { format } from "date-fns";
import { ptBR } from "date-fns/locale";
import { AppShell } from "@/components/AppShell";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import {
  Select, SelectContent, SelectItem, SelectTrigger, SelectValue,
} from "@/components/ui/select";
import {
  Table, TableBody, TableCell, TableHead, TableHeader, TableRow,
} from "@/components/ui/table";
import {
  Dialog, DialogContent, DialogDescription, DialogFooter, DialogHeader, DialogTitle,
} from "@/components/ui/dialog";
import { ChevronDown, ChevronRight, Loader2, RefreshCw, FlaskConical, MapPin, ExternalLink } from "lucide-react";
import {
  getConsolidatedRoutes,
  listTechniciansLite,
  type ConsolidatedReport,
  type TechnicianSummary,
} from "@/lib/api/consolidated-routes.functions";
import { getRouteDetails } from "@/lib/api/daily-routes.functions";
import { Phase5RouteMap } from "@/components/routing/Phase5RouteMap";

const fmtKm = (v: number) => `${(v || 0).toFixed(2)} km`;
const fmtNum = (v: number, d = 2) => (v || 0).toFixed(d);

function defaultRange() {
  const end = new Date();
  const start = new Date();
  start.setDate(end.getDate() - 7);
  return {
    start: format(start, "yyyy-MM-dd"),
    end: format(end, "yyyy-MM-dd"),
  };
}

export default function ConsolidatedRoutesPage() {
  const getReportFn = useServerFn(getConsolidatedRoutes);
  const listTechsFn = useServerFn(listTechniciansLite);

  const { start, end } = defaultRange();
  const [startDate, setStartDate] = useState(start);
  const [endDate, setEndDate] = useState(end);
  const [technicianId, setTechnicianId] = useState<string>("__all__");
  const [routeStatus, setRouteStatus] = useState<string>("__all__");
  const [techs, setTechs] = useState<{ id: string; technician_name: string }[]>([]);
  const [report, setReport] = useState<ConsolidatedReport | null>(null);
  const [loading, setLoading] = useState(false);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [expanded, setExpanded] = useState<Set<string>>(new Set());

  useEffect(() => {
    listTechsFn()
      .then((data) => setTechs(Array.isArray(data) ? data : []))
      .catch((e) => console.error("[ConsolidatedRoutes] listTechs failed", e));
  }, []);

  async function load() {
    setLoading(true);
    setLoadError(null);
    try {
      const dataResp = await getReportFn({
        data: {
          startDate,
          endDate,
          technicianId: technicianId === "__all__" ? undefined : technicianId,
          routeStatus: routeStatus === "__all__" ? undefined : routeStatus,
        },
      });
      setReport(dataResp);
    } catch (e: any) {
      console.error("[ConsolidatedRoutes] load failed", e);
      setLoadError(e?.message || "Não foi possível carregar o consolidado.");
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => { load(); /* eslint-disable-next-line */ }, []);

  function toggle(id: string) {
    setExpanded((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }

  const totals = report?.totals;

  return (
    <AppShell>
      <main className="container mx-auto space-y-6 px-6 py-8">
        <header className="flex flex-col gap-2 md:flex-row md:items-end md:justify-between">
          <div>
            <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
              Resultado Operacional
            </p>
            <div className="mt-1 flex items-center gap-2">
              <h1 className="text-[24px] font-semibold leading-8 text-foreground">
                Consolidado de Deslocamento
              </h1>
              <Badge variant="outline" className="border-amber-400 text-amber-600">
                <FlaskConical className="mr-1 h-3 w-3" /> Experimental
              </Badge>
            </div>
            <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
              Visão consolidada de KM calculado/aprovado por técnico no período selecionado.
            </p>
          </div>
        </header>

        {/* Filtros */}
        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-base">Filtros</CardTitle>
          </CardHeader>
          <CardContent>
            <div className="grid grid-cols-1 gap-3 md:grid-cols-5">
              <div>
                <Label className="text-xs">Data inicial</Label>
                <Input type="date" value={startDate} onChange={(e) => setStartDate(e.target.value)} />
              </div>
              <div>
                <Label className="text-xs">Data final</Label>
                <Input type="date" value={endDate} onChange={(e) => setEndDate(e.target.value)} />
              </div>
              <div>
                <Label className="text-xs">Técnico</Label>
                <Select value={technicianId} onValueChange={setTechnicianId}>
                  <SelectTrigger><SelectValue placeholder="Todos" /></SelectTrigger>
                  <SelectContent>
                    <SelectItem value="__all__">Todos</SelectItem>
                    {techs.map((t) => (
                      <SelectItem key={t.id} value={t.id}>{t.technician_name}</SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              </div>
              <div>
                <Label className="text-xs">Status da rota</Label>
                <Select value={routeStatus} onValueChange={setRouteStatus}>
                  <SelectTrigger><SelectValue /></SelectTrigger>
                  <SelectContent>
                    <SelectItem value="__all__">Todos</SelectItem>
                    <SelectItem value="LOCKED">Bloqueada</SelectItem>
                    <SelectItem value="CALCULATED">Calculada</SelectItem>
                    <SelectItem value="READY_FOR_CALCULATION">Pronta</SelectItem>
                    <SelectItem value="PENDING">Pendente GEO</SelectItem>
                    <SelectItem value="DRAFT">Rascunho</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div className="flex items-end">
                <Button onClick={load} disabled={loading} className="w-full">
                  {loading ? <Loader2 className="mr-1 h-4 w-4 animate-spin" /> : <RefreshCw className="mr-1 h-4 w-4" />}
                  Atualizar
                </Button>
              </div>
            </div>
          </CardContent>
        </Card>

        {/* Cards de resumo */}
        {totals && (
          <div className="grid grid-cols-2 gap-3 md:grid-cols-4 lg:grid-cols-6">
            <SummaryCard label="KM total" value={fmtKm(totals.total_km)} accent="text-primary" />
            <SummaryCard label="KM aprovado" value={fmtKm(totals.approved_km)} accent="text-green-600" />
            <SummaryCard label="KM pendente" value={fmtKm(totals.pending_km)} accent="text-amber-600" />
            <SummaryCard label="Técnicos" value={String(totals.technicians)} />
            <SummaryCard label="Rotas totais" value={String(totals.routes_total)} />
            <SummaryCard label="Rotas bloqueadas" value={String(totals.routes_locked)} accent="text-green-600" />
            <SummaryCard label="Rotas pendentes" value={String(totals.routes_pending)} accent="text-amber-600" />
            <SummaryCard label="Pendência GEO" value={String(totals.routes_geo_failures)} accent="text-red-600" />
            <SummaryCard label="Visitas totais" value={String(totals.visits_total)} />
            <SummaryCard label="Média KM/rota" value={fmtKm(totals.avg_km_per_route)} />
            <SummaryCard label="Média KM/técnico" value={fmtKm(totals.avg_km_per_technician)} />
          </div>
        )}

        {/* Tabela por técnico */}
        <Card>
          <CardHeader className="pb-2">
            <CardTitle className="text-base">Consolidado por Técnico</CardTitle>
          </CardHeader>
          <CardContent>
            {loadError ? (
              <div className="rounded-md border border-destructive/30 bg-destructive/5 p-4 text-sm text-destructive">
                <div className="font-medium">Não foi possível carregar o consolidado.</div>
                <div className="mt-1 text-xs opacity-80">{loadError}</div>
                <Button size="sm" variant="outline" className="mt-3" onClick={load}>Tentar novamente</Button>
              </div>
            ) : loading && !report ? (
              <div className="flex justify-center py-8"><Loader2 className="h-5 w-5 animate-spin" /></div>
            ) : !report?.byTechnician?.length ? (
              <p className="py-6 text-center text-sm text-muted-foreground">
                Nenhuma rota encontrada no período.
              </p>
            ) : (
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead className="w-8"></TableHead>
                    <TableHead>Técnico</TableHead>
                    <TableHead className="text-right">Dias</TableHead>
                    <TableHead className="text-right">KM total</TableHead>
                    <TableHead className="text-right">Média/dia</TableHead>
                    <TableHead className="text-right">Visitas</TableHead>
                    <TableHead className="text-right">KM/visita</TableHead>
                    <TableHead className="text-right">Bloqueadas</TableHead>
                    <TableHead className="text-right">Pendentes</TableHead>
                    <TableHead className="text-right">GEO Falha</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {report.byTechnician.map((t) => (
                    <TechRow
                      key={t.technician_id}
                      t={t}
                      expanded={expanded.has(t.technician_id)}
                      onToggle={() => toggle(t.technician_id)}
                    />
                  ))}
                </TableBody>
              </Table>
            )}
          </CardContent>
        </Card>
      </main>
    </AppShell>
  );
}

function SummaryCard({ label, value, accent }: { label: string; value: string; accent?: string }) {
  return (
    <div className="rounded-lg border bg-card p-3">
      <div className="text-xs text-muted-foreground">{label}</div>
      <div className={`mt-1 text-xl font-semibold ${accent ?? ""}`}>{value}</div>
    </div>
  );
}

function TechRow({ t, expanded, onToggle }: { t: TechnicianSummary; expanded: boolean; onToggle: () => void }) {
  const [viewing, setViewing] = useState<{ routeId: string; date: string; technicianId: string; technicianName: string } | null>(null);

  return (
    <>
      <TableRow className="cursor-pointer hover:bg-muted/50" onClick={onToggle}>
        <TableCell>
          {expanded ? <ChevronDown className="h-4 w-4" /> : <ChevronRight className="h-4 w-4" />}
        </TableCell>
        <TableCell className="font-medium">{t.technician_name}</TableCell>
        <TableCell className="text-right">{t.days_with_route}</TableCell>
        <TableCell className="text-right font-semibold">{fmtKm(t.total_km)}</TableCell>
        <TableCell className="text-right">{fmtKm(t.avg_km_per_day)}</TableCell>
        <TableCell className="text-right">{t.total_visits}</TableCell>
        <TableCell className="text-right">{fmtNum(t.avg_km_per_visit)} km</TableCell>
        <TableCell className="text-right">
          <Badge variant="outline" className="border-green-300 text-green-700">
            {t.routes_locked}/{t.routes_total}
          </Badge>
        </TableCell>
        <TableCell className="text-right">{t.routes_pending}</TableCell>
        <TableCell className="text-right">
          {t.routes_geo_failures > 0 ? (
            <Badge variant="outline" className="border-red-300 text-red-700">{t.routes_geo_failures}</Badge>
          ) : "—"}
        </TableCell>
      </TableRow>
      {expanded && (
        <TableRow>
          <TableCell colSpan={10} className="bg-muted/30 p-0">
            <div className="p-4">
              <h4 className="mb-2 text-sm font-medium">Detalhe por dia</h4>
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Data</TableHead>
                    <TableHead className="text-right">KM</TableHead>
                    <TableHead>Fonte</TableHead>
                    <TableHead>Status</TableHead>
                    <TableHead className="text-right">Visitas (encontr./total)</TableHead>
                    <TableHead>GEO</TableHead>
                    <TableHead className="text-right">Ação</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {t.days.map((d) => (
                    <TableRow key={d.route_id}>
                      <TableCell>{format(new Date(d.route_date + "T00:00:00"), "dd/MM/yyyy", { locale: ptBR })}</TableCell>
                      <TableCell className="text-right font-medium">{fmtKm(d.km)}</TableCell>
                      <TableCell>
                        <Badge variant="outline" className="text-xs">{d.km_source}</Badge>
                      </TableCell>
                      <TableCell>
                        <StatusBadge status={d.status} />
                      </TableCell>
                      <TableCell className="text-right">
                        {d.total_visits_found}/{d.total_visits}
                      </TableCell>
                      <TableCell>
                        {d.has_geocoding_failures ? (
                          <Badge variant="outline" className="border-red-300 text-red-700">Falha</Badge>
                        ) : d.has_geocoding_warnings ? (
                          <Badge variant="outline" className="border-amber-300 text-amber-700">Aviso</Badge>
                        ) : (
                          <span className="text-xs text-muted-foreground">OK</span>
                        )}
                      </TableCell>
                      <TableCell className="text-right">
                        <Button
                          size="sm"
                          variant="outline"
                          onClick={() => setViewing({
                            routeId: d.route_id,
                            date: d.route_date,
                            technicianId: t.technician_id,
                            technicianName: t.technician_name,
                          })}
                        >
                          <MapPin className="mr-1 h-3 w-3" /> Visualizar rota
                        </Button>
                      </TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </div>
          </TableCell>
        </TableRow>
      )}
      <RouteViewerDialog data={viewing} onClose={() => setViewing(null)} />
    </>
  );
}

function RouteViewerDialog({
  data,
  onClose,
}: {
  data: { routeId: string; date: string; technicianId: string; technicianName: string } | null;
  onClose: () => void;
}) {
  const getDetailsFn = useServerFn(getRouteDetails);
  const [details, setDetails] = useState<any>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let cancelled = false;
    if (!data) { setDetails(null); setError(null); return; }
    setLoading(true);
    setError(null);
    getDetailsFn({ data: { routeId: data.routeId } })
      .then((r) => { if (!cancelled) setDetails(r); })
      .catch((e: any) => { if (!cancelled) setError(e?.message || "Falha ao carregar rota."); })
      .finally(() => { if (!cancelled) setLoading(false); });
    return () => { cancelled = true; };
  }, [data?.routeId]);

  const mapPoints = useMemo(() => {
    if (!details?.waypoints) return [];
    return details.waypoints
      .filter((wp: any) => !wp.is_excluded)
      .map((wp: any, idx: number) => {
        const isVisit = wp.waypoint_type === 'VISIT';
        const isManual = wp.waypoint_type === 'MANUAL_STOP';
        const isBaseStart = wp.waypoint_type === 'BASE_START';
        let label = isBaseStart ? 'Início Base' : 'Fim Base';
        if (isVisit) label = `OS: ${wp.operational_visits?.work_order || 'Visita'}`;
        if (isManual) label = `Parada: ${wp.operational_visits?.stop_reason || 'Manual'}`;
        return {
          lat: wp.snapshot_latitude,
          lng: wp.snapshot_longitude,
          label,
          sequence_number: idx + 1,
          status: 'completed',
          type: (isVisit || isManual) ? 'visit' : 'base',
          original_address: (isVisit || isManual) ? wp.operational_visits?.destination_address : 'Endereço Base',
          technician: details?.route?.technicians?.technician_name,
        };
      });
  }, [details]);

  const open = !!data;
  return (
    <Dialog open={open} onOpenChange={(o) => { if (!o) onClose(); }}>
      <DialogContent className="max-w-5xl">
        <DialogHeader>
          <DialogTitle>
            Rota — {data?.technicianName} · {data ? format(new Date(data.date + "T00:00:00"), "dd/MM/yyyy", { locale: ptBR }) : ""}
          </DialogTitle>
          <DialogDescription>
            Visualização somente leitura. Para editar, recalcular ou aprovar, abra em Rotas do Dia.
          </DialogDescription>
        </DialogHeader>

        {loading ? (
          <div className="flex h-[400px] items-center justify-center"><Loader2 className="h-5 w-5 animate-spin" /></div>
        ) : error ? (
          <p className="text-sm text-destructive">{error}</p>
        ) : !details || !details.route ? (
          <p className="text-sm text-muted-foreground">Rota não encontrada para este dia.</p>
        ) : (
          <div className="grid grid-cols-1 lg:grid-cols-12 gap-4">
            <div className="lg:col-span-7">
              <div className="rounded-md overflow-hidden border h-[420px]">
                <Phase5RouteMap points={mapPoints} geometry={details.route?.route_geometry} />
              </div>
              <div className="mt-3 grid grid-cols-2 md:grid-cols-4 gap-2 text-xs">
                <Stat label="KM" value={fmtKm(details.route?.total_km || 0)} />
                <Stat label="Fonte KM" value={details.route?.km_source || "—"} />
                <Stat label="Visitas" value={String(mapPoints.filter((p: any) => p.type === 'visit').length)} />
                <Stat label="Status" value={details.route?.status || "—"} />
              </div>
            </div>
            <div className="lg:col-span-5">
              <div className="text-xs font-semibold uppercase tracking-wider text-muted-foreground mb-2">Sequência</div>
              <div className="max-h-[420px] overflow-y-auto rounded-md border divide-y">
                {(details.waypoints || []).filter((w: any) => !w.is_excluded).map((wp: any, idx: number) => {
                  const visit = wp.operational_visits;
                  const isVisit = wp.waypoint_type === 'VISIT';
                  const isManual = wp.waypoint_type === 'MANUAL_STOP';
                  const title = isVisit
                    ? `OS ${visit?.work_order || 'S/N'} · Contrato ${visit?.contract_number || 'S/N'}`
                    : isManual
                      ? `PARADA: ${(visit?.stop_reason || 'MANUAL').replace(/_/g, ' ')}`
                      : (wp.waypoint_type === 'BASE_START' ? 'BASE INÍCIO' : 'BASE FIM');
                  const addr = (isVisit || isManual)
                    ? (visit?.normalized_address || visit?.destination_address || '—')
                    : (details.route?.technicians?.addresses?.full_address || 'Endereço Base');
                  return (
                    <div key={wp.id} className="p-2 text-xs">
                      <div className="flex items-center gap-2">
                        <span className="font-bold min-w-[18px]">{idx + 1}</span>
                        <span className="font-medium truncate">{title}</span>
                      </div>
                      <div className="ml-6 text-muted-foreground truncate">{addr}</div>
                    </div>
                  );
                })}
              </div>
            </div>
          </div>
        )}

        <DialogFooter className="gap-2">
          <Button variant="outline" onClick={onClose}>Fechar</Button>
          {data && (
            <Button
              onClick={() => {
                onClose();
                window.location.assign(`/routes?date=${encodeURIComponent(data.date)}&tech=${encodeURIComponent(data.technicianId)}`);
              }}
            >
              <ExternalLink className="mr-1 h-3 w-3" /> Abrir em Rotas do Dia
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}

function Stat({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-md border bg-card p-2">
      <div className="text-[10px] uppercase tracking-wider text-muted-foreground">{label}</div>
      <div className="mt-0.5 font-medium">{value}</div>
    </div>
  );
}

function StatusBadge({ status }: { status: string }) {
  const map: Record<string, { label: string; cls: string }> = {
    LOCKED: { label: "Bloqueada", cls: "bg-slate-500 text-white" },
    CALCULATED: { label: "Calculada", cls: "bg-green-500 text-white" },
    READY_FOR_CALCULATION: { label: "Pronta", cls: "border-blue-500 text-blue-600" },
    PENDING: { label: "Pendente GEO", cls: "border-amber-500 text-amber-600" },
    DRAFT: { label: "Rascunho", cls: "" },
  };
  const m = map[status] ?? { label: status, cls: "" };
  return <Badge variant="outline" className={m.cls}>{m.label}</Badge>;
}
