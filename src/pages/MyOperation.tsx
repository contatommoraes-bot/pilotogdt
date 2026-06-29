import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { Link } from "@tanstack/react-router";
import {
  ChevronLeft,
  ChevronRight,
  Loader2,
  MapPin,
  AlertTriangle,
  CheckCircle2,
  Clock,
  Users,
  Navigation,
  TrendingUp,
  ListChecks,
  CalendarDays,
} from "lucide-react";
import { format, addMonths, startOfMonth, endOfMonth, addDays, isSameDay, parseISO } from "date-fns";
import { ptBR } from "date-fns/locale";

import { AppShell } from "@/components/AppShell";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";

import { useCurrentProfile } from "@/hooks/use-current-profile";
import { isReadOnly, roleOf } from "@/lib/permissions";
import { listDailyRoutes } from "@/lib/api/daily-routes.functions";
import {
  getOperationMonthOverview,
  type DayStatus,
} from "@/lib/api/my-operation.functions";

const STATUS_LABEL: Record<DayStatus, string> = {
  NO_DATA: "Sem dados",
  PENDING: "Pendente",
  CALCULATED: "Calculado",
  APPROVED: "Aprovado",
  PARTIAL: "Parcial",
};

const STATUS_DOT: Record<DayStatus, string> = {
  NO_DATA: "bg-muted",
  PENDING: "bg-amber-400",
  CALCULATED: "bg-sky-500",
  APPROVED: "bg-emerald-500",
  PARTIAL: "bg-orange-500",
};

const STATUS_CELL_BG: Record<DayStatus, string> = {
  NO_DATA: "bg-muted/30",
  PENDING: "bg-amber-50 dark:bg-amber-950/30",
  CALCULATED: "bg-sky-50 dark:bg-sky-950/30",
  APPROVED: "bg-emerald-50 dark:bg-emerald-950/30",
  PARTIAL: "bg-orange-50 dark:bg-orange-950/30",
};

function fmtDate(d: Date) {
  return format(d, "yyyy-MM-dd");
}

function technicianStatusLabel(s: string): { label: string; tone: string } {
  switch (s) {
    case "LOCKED":
      return { label: "Aprovado/Bloqueado", tone: "bg-emerald-100 text-emerald-800 border-emerald-200" };
    case "CALCULATED":
      return { label: "Aguardando aprovação", tone: "bg-sky-100 text-sky-800 border-sky-200" };
    case "READY_FOR_CALCULATION":
      return { label: "Pronto para cálculo", tone: "bg-indigo-100 text-indigo-800 border-indigo-200" };
    case "DRAFT":
      return { label: "Em rascunho", tone: "bg-slate-100 text-slate-800 border-slate-200" };
    case "PENDING_GEO":
      return { label: "GEO pendente", tone: "bg-amber-100 text-amber-800 border-amber-200" };
    case "NO_VISITS":
      return { label: "Sem dados", tone: "bg-muted text-muted-foreground border-border" };
    default:
      return { label: s || "—", tone: "bg-muted text-muted-foreground border-border" };
  }
}

export default function MyOperationPage() {
  const { data: profile, isLoading: loadingProfile } = useCurrentProfile();
  const role = roleOf(profile);
  const readOnly = isReadOnly(profile);

  const [selectedDate, setSelectedDate] = useState<string>(fmtDate(new Date()));
  const [monthCursor, setMonthCursor] = useState<Date>(startOfMonth(new Date()));

  const monthStr = format(monthCursor, "yyyy-MM");

  const monthFn = useServerFn(getOperationMonthOverview);
  const dayFn = useServerFn(listDailyRoutes);

  const monthQuery = useQuery({
    queryKey: ["my-operation-month", monthStr, role],
    queryFn: () => monthFn({ data: { month: monthStr } }),
    enabled: !!role,
    staleTime: 30_000,
  });

  const dayQuery = useQuery({
    queryKey: ["my-operation-day", selectedDate, role],
    queryFn: () => dayFn({ data: { date: selectedDate } }),
    enabled: !!role,
    staleTime: 15_000,
  });

  const days = monthQuery.data?.days ?? {};
  const totalTechs = monthQuery.data?.total_visible_technicians ?? 0;
  const dayRoutes: any[] = dayQuery.data ?? [];

  const summary = useMemo(() => {
    const withRoute = dayRoutes.filter((r) => r.route_id).length;
    const calculated = dayRoutes.filter((r) => r.status === "CALCULATED").length;
    const locked = dayRoutes.filter((r) => r.status === "LOCKED").length;
    const pending = dayRoutes.filter(
      (r) =>
        r.base_status !== "OK" ||
        (r.visits_geo_pending || 0) > 0 ||
        r.status === "PENDING_GEO" ||
        r.status === "READY_FOR_CALCULATION",
    ).length;
    const visits = dayRoutes.reduce((acc, r) => acc + (r.visits_count || 0), 0);
    const km = dayRoutes.reduce((acc, r) => acc + (Number(r.total_km) || 0), 0);
    return { withRoute, calculated, locked, pending, visits, km };
  }, [dayRoutes]);

  const pendings = useMemo(() => {
    const out: { tech_id: string; tech: string; type: string; qty?: number; action: string; cta: string }[] = [];
    for (const r of dayRoutes) {
      if (r.base_status === "NO_BASE") {
        out.push({ tech_id: r.technician_id, tech: r.technician_name, type: "Sem base cadastrada", action: "base", cta: "Cadastrar base" });
        continue;
      }
      if (r.base_status === "NO_GEO") {
        out.push({ tech_id: r.technician_id, tech: r.technician_name, type: "Base sem geolocalização", action: "base", cta: "Corrigir base" });
      }
      if ((r.visits_geo_pending || 0) > 0) {
        out.push({
          tech_id: r.technician_id,
          tech: r.technician_name,
          type: "Visitas sem GEO",
          qty: r.visits_geo_pending,
          action: "route",
          cta: "Corrigir GEO",
        });
      }
      if (!r.route_id && r.status === "READY_FOR_CALCULATION") {
        out.push({ tech_id: r.technician_id, tech: r.technician_name, type: "Rota não calculada", action: "route", cta: "Calcular rota" });
      }
      if (r.status === "CALCULATED") {
        out.push({ tech_id: r.technician_id, tech: r.technician_name, type: "Aguardando aprovação", action: "route", cta: "Abrir rota" });
      }
    }
    // Ordenação por prioridade da regra.
    const order = ["Sem base cadastrada", "Base sem geolocalização", "Visitas sem GEO", "Rota não calculada", "Aguardando aprovação"];
    out.sort((a, b) => order.indexOf(a.type) - order.indexOf(b.type));
    return out;
  }, [dayRoutes]);

  // Calendar grid (segunda a domingo).
  const calendar = useMemo(() => {
    const start = startOfMonth(monthCursor);
    const end = endOfMonth(monthCursor);
    // start weekday (0=Sun..6=Sat) → shift to Monday-first
    const firstDow = (start.getDay() + 6) % 7;
    const cells: Array<{ date: Date | null; key: string }> = [];
    for (let i = 0; i < firstDow; i++) cells.push({ date: null, key: `pad-${i}` });
    for (let d = new Date(start); d <= end; d = addDays(d, 1)) {
      cells.push({ date: new Date(d), key: fmtDate(d) });
    }
    while (cells.length % 7 !== 0) cells.push({ date: null, key: `tail-${cells.length}` });
    return cells;
  }, [monthCursor]);

  if (loadingProfile) {
    return (
      <AppShell>
        <div className="flex items-center justify-center p-12 text-sm text-muted-foreground">
          <Loader2 className="mr-2 h-4 w-4 animate-spin" /> Carregando...
        </div>
      </AppShell>
    );
  }

  if (!role) {
    return (
      <AppShell>
        <EmptyBlock title="Sem permissão" body="Seu perfil não possui acesso a esta operação." />
      </AppShell>
    );
  }

  return (
    <AppShell>
      <div className="mx-auto w-full max-w-7xl space-y-6 p-4 md:p-6">
        {/* Cabeçalho */}
        <header className="space-y-1">
          <h1 className="text-2xl font-bold tracking-tight">Minha Operação</h1>
          <p className="text-sm text-muted-foreground">
            Acompanhe o status diário das rotas, pendências e técnicos da sua equipe.
          </p>
        </header>

        {/* Filtros */}
        <div className="flex flex-wrap items-end gap-3">
          <div className="space-y-1">
            <label className="text-xs font-medium text-muted-foreground">Data</label>
            <Input
              type="date"
              value={selectedDate}
              onChange={(e) => {
                const v = e.target.value;
                if (v) {
                  setSelectedDate(v);
                  const d = parseISO(v);
                  setMonthCursor(startOfMonth(d));
                }
              }}
              className="h-9 w-[170px]"
            />
          </div>
          <div className="space-y-1">
            <label className="text-xs font-medium text-muted-foreground">Mês</label>
            <div className="flex items-center gap-1">
              <Button variant="outline" size="icon" className="h-9 w-9" onClick={() => setMonthCursor(addMonths(monthCursor, -1))}>
                <ChevronLeft className="h-4 w-4" />
              </Button>
              <div className="flex h-9 min-w-[150px] items-center justify-center rounded-md border bg-card px-3 text-sm capitalize">
                {format(monthCursor, "MMMM yyyy", { locale: ptBR })}
              </div>
              <Button variant="outline" size="icon" className="h-9 w-9" onClick={() => setMonthCursor(addMonths(monthCursor, 1))}>
                <ChevronRight className="h-4 w-4" />
              </Button>
            </div>
          </div>
          <div className="ml-auto text-xs text-muted-foreground">
            Perfil: <span className="font-semibold uppercase">{role}</span>
            {readOnly && <span className="ml-2 rounded bg-muted px-2 py-0.5">somente leitura</span>}
          </div>
        </div>

        {/* Resumo do dia */}
        <section className="grid grid-cols-2 gap-3 sm:grid-cols-4 lg:grid-cols-4">
          <SummaryCard icon={<Users className="h-4 w-4" />} label="Técnicos da equipe" value={totalTechs} />
          <SummaryCard icon={<Navigation className="h-4 w-4" />} label="Com rota no dia" value={summary.withRoute} hint={`${dayRoutes.length} com movimento`} />
          <SummaryCard icon={<MapPin className="h-4 w-4" />} label="Rotas calculadas" value={summary.calculated} />
          <SummaryCard icon={<Clock className="h-4 w-4" />} label="Aguardando aprovação" value={summary.calculated} />
          <SummaryCard icon={<CheckCircle2 className="h-4 w-4" />} label="Aprovadas/Bloqueadas" value={summary.locked} />
          <SummaryCard icon={<AlertTriangle className="h-4 w-4" />} label="Pendências" value={summary.pending} tone={summary.pending > 0 ? "warn" : undefined} />
          <SummaryCard icon={<ListChecks className="h-4 w-4" />} label="Visitas do dia" value={summary.visits} />
          <SummaryCard icon={<TrendingUp className="h-4 w-4" />} label="KM calculado" value={summary.km.toFixed(1)} />
        </section>

        <div className="grid gap-6 lg:grid-cols-3">
          {/* Calendário */}
          <Card className="lg:col-span-2">
            <CardHeader className="flex flex-row items-center justify-between space-y-0 pb-3">
              <CardTitle className="flex items-center gap-2 text-base">
                <CalendarDays className="h-4 w-4" /> Calendário operacional
              </CardTitle>
              {monthQuery.isFetching && <Loader2 className="h-4 w-4 animate-spin text-muted-foreground" />}
            </CardHeader>
            <CardContent>
              <div className="mb-2 grid grid-cols-7 gap-1 text-center text-[11px] font-medium uppercase text-muted-foreground">
                {["Seg", "Ter", "Qua", "Qui", "Sex", "Sáb", "Dom"].map((d) => (
                  <div key={d}>{d}</div>
                ))}
              </div>
              <div className="grid grid-cols-7 gap-1">
                {calendar.map((cell) => {
                  if (!cell.date) return <div key={cell.key} className="h-16 rounded" />;
                  const k = fmtDate(cell.date);
                  const agg = days[k];
                  const status: DayStatus = agg?.status ?? "NO_DATA";
                  const isSel = isSameDay(cell.date, parseISO(selectedDate));
                  const isToday = isSameDay(cell.date, new Date());
                  return (
                    <button
                      key={cell.key}
                      onClick={() => setSelectedDate(k)}
                      className={[
                        "group relative flex h-16 flex-col items-start justify-between rounded border p-1.5 text-left transition",
                        STATUS_CELL_BG[status],
                        isSel ? "ring-2 ring-primary border-primary" : "hover:border-foreground/40",
                      ].join(" ")}
                      title={`${k} — ${STATUS_LABEL[status]}`}
                    >
                      <div className="flex w-full items-center justify-between">
                        <span className={`text-xs font-semibold ${isToday ? "text-primary" : ""}`}>{cell.date.getDate()}</span>
                        <span className={`h-2 w-2 rounded-full ${STATUS_DOT[status]}`} />
                      </div>
                      {agg && agg.techs_with_movement > 0 && (
                        <div className="text-[10px] leading-tight text-muted-foreground">
                          {agg.techs_with_movement} téc · {agg.visits_total} vis
                          {agg.pending_techs > 0 && <span className="ml-1 text-amber-600">·{agg.pending_techs}!</span>}
                        </div>
                      )}
                    </button>
                  );
                })}
              </div>
              <div className="mt-3 flex flex-wrap items-center gap-3 text-[11px] text-muted-foreground">
                {(Object.keys(STATUS_LABEL) as DayStatus[]).map((s) => (
                  <span key={s} className="flex items-center gap-1.5">
                    <span className={`h-2 w-2 rounded-full ${STATUS_DOT[s]}`} /> {STATUS_LABEL[s]}
                  </span>
                ))}
              </div>
            </CardContent>
          </Card>

          {/* Pendências */}
          <Card>
            <CardHeader className="pb-3">
              <CardTitle className="flex items-center gap-2 text-base">
                <AlertTriangle className="h-4 w-4 text-amber-500" /> Pendências da operação
              </CardTitle>
            </CardHeader>
            <CardContent className="space-y-2">
              {dayQuery.isLoading ? (
                <div className="flex items-center gap-2 text-sm text-muted-foreground">
                  <Loader2 className="h-3 w-3 animate-spin" /> Carregando...
                </div>
              ) : pendings.length === 0 ? (
                <p className="rounded border border-dashed p-4 text-center text-sm text-muted-foreground">
                  Nenhuma pendência encontrada para o dia selecionado.
                </p>
              ) : (
                pendings.slice(0, 12).map((p, i) => (
                  <div key={`${p.tech_id}-${p.type}-${i}`} className="flex items-start justify-between gap-2 rounded border bg-card p-2.5">
                    <div className="min-w-0">
                      <div className="truncate text-sm font-medium">{p.tech}</div>
                      <div className="truncate text-xs text-muted-foreground">
                        {p.type}
                        {p.qty != null ? ` — ${p.qty}` : ""}
                      </div>
                    </div>
                    <Link
                      to={p.action === "base" ? "/technicians-base" : "/routes"}
                      search={p.action === "base" ? undefined : ({ date: selectedDate, tech: p.tech_id } as any)}
                      // search é passado via URL pelo DailyRoutes (lê window.location.search)
                      onClick={(e) => {
                        if (p.action !== "base") {
                          // garante ?date=&tech= mesmo sem schema de search no route
                          e.preventDefault();
                          window.location.href = `/routes?date=${selectedDate}&tech=${p.tech_id}`;
                        }
                      }}
                    >
                      <Button size="sm" variant="outline" className="h-7 px-2 text-xs">
                        {p.cta}
                      </Button>
                    </Link>
                  </div>
                ))
              )}
              {pendings.length > 12 && (
                <div className="text-center text-xs text-muted-foreground">+{pendings.length - 12} pendências</div>
              )}
            </CardContent>
          </Card>
        </div>

        {/* Lista de técnicos */}
        <Card>
          <CardHeader className="flex flex-row items-center justify-between space-y-0 pb-3">
            <CardTitle className="text-base">
              Técnicos em {format(parseISO(selectedDate), "dd 'de' MMMM", { locale: ptBR })}
            </CardTitle>
            {dayQuery.isFetching && <Loader2 className="h-4 w-4 animate-spin text-muted-foreground" />}
          </CardHeader>
          <CardContent>
            {dayQuery.isLoading ? (
              <div className="flex items-center gap-2 p-4 text-sm text-muted-foreground">
                <Loader2 className="h-4 w-4 animate-spin" /> Carregando técnicos...
              </div>
            ) : totalTechs === 0 ? (
              <EmptyBlock title="Sem técnicos vinculados" body="Nenhum técnico vinculado ao seu perfil." />
            ) : dayRoutes.length === 0 ? (
              <EmptyBlock title="Sem dados no dia" body="Nenhuma rota ou visita encontrada para esta data." />
            ) : (
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead>Técnico</TableHead>
                    <TableHead>Status</TableHead>
                    <TableHead className="text-right">Visitas</TableHead>
                    <TableHead className="text-right">KM</TableHead>
                    <TableHead>Pendências</TableHead>
                    <TableHead className="w-[160px]">Ação</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {dayRoutes.map((r: any) => {
                    const s = technicianStatusLabel(r.status);
                    const pendBits: string[] = [];
                    if (r.base_status === "NO_BASE") pendBits.push("Sem base");
                    if (r.base_status === "NO_GEO") pendBits.push("Base sem GEO");
                    if ((r.visits_geo_pending || 0) > 0) pendBits.push(`${r.visits_geo_pending} visita(s) sem GEO`);
                    if (r.has_geocoding_failures) pendBits.push("Falhas GEO");
                    const action = r.base_status === "NO_BASE" ? "base" : "route";
                    const cta =
                      r.base_status === "NO_BASE"
                        ? "Cadastrar base"
                        : !r.route_id && (r.visits_geo_pending || 0) > 0
                          ? "Corrigir pendência"
                          : !r.route_id
                            ? "Abrir Rotas do Dia"
                            : "Abrir rota";
                    return (
                      <TableRow key={r.technician_id}>
                        <TableCell className="font-medium">{r.technician_name}</TableCell>
                        <TableCell>
                          <Badge variant="outline" className={s.tone}>
                            {s.label}
                          </Badge>
                        </TableCell>
                        <TableCell className="text-right tabular-nums">{r.visits_count || r.total_visits || 0}</TableCell>
                        <TableCell className="text-right tabular-nums">{Number(r.total_km || 0).toFixed(1)}</TableCell>
                        <TableCell className="text-xs text-muted-foreground">
                          {pendBits.length ? pendBits.join(" · ") : "—"}
                        </TableCell>
                        <TableCell>
                          {action === "base" ? (
                            <Link to="/technicians-base">
                              <Button size="sm" variant="outline" className="h-7 px-2 text-xs">
                                {cta}
                              </Button>
                            </Link>
                          ) : (
                            <a href={`/routes?date=${selectedDate}&tech=${r.technician_id}`}>
                              <Button size="sm" variant="outline" className="h-7 px-2 text-xs">
                                {cta}
                              </Button>
                            </a>
                          )}
                        </TableCell>
                      </TableRow>
                    );
                  })}
                </TableBody>
              </Table>
            )}
          </CardContent>
        </Card>
      </div>
    </AppShell>
  );
}

function SummaryCard({
  icon,
  label,
  value,
  hint,
  tone,
}: {
  icon: React.ReactNode;
  label: string;
  value: number | string;
  hint?: string;
  tone?: "warn";
}) {
  return (
    <Card className={tone === "warn" ? "border-amber-300" : undefined}>
      <CardContent className="p-3">
        <div className="flex items-center gap-2 text-xs text-muted-foreground">
          {icon}
          <span className="truncate">{label}</span>
        </div>
        <div className="mt-1 text-2xl font-semibold tabular-nums">{value}</div>
        {hint && <div className="text-[11px] text-muted-foreground">{hint}</div>}
      </CardContent>
    </Card>
  );
}

function EmptyBlock({ title, body }: { title: string; body: string }) {
  return (
    <div className="rounded border border-dashed p-6 text-center">
      <div className="text-sm font-medium">{title}</div>
      <div className="mt-1 text-xs text-muted-foreground">{body}</div>
    </div>
  );
}
