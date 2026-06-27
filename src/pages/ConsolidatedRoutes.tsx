import { useEffect, useMemo, useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { useNavigate } from "@tanstack/react-router";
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
  const [expanded, setExpanded] = useState<Set<string>>(new Set());

  useEffect(() => {
    listTechsFn().then(setTechs).catch(() => {});
  }, []);

  async function load() {
    setLoading(true);
    try {
      const data = await getReportFn({
        data: {
          startDate,
          endDate,
          technicianId: technicianId === "__all__" ? undefined : technicianId,
          routeStatus: routeStatus === "__all__" ? undefined : routeStatus,
        },
      });
      setReport(data);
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
            {loading && !report ? (
              <div className="flex justify-center py-8"><Loader2 className="h-5 w-5 animate-spin" /></div>
            ) : !report?.byTechnician.length ? (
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
                        <Button asChild size="sm" variant="outline">
                          <Link to="/routes">Abrir</Link>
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
    </>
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
