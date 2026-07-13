import { createFileRoute, useNavigate, Link } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { useEffect, useRef, useState } from "react";
import { Progress } from "@/components/ui/progress";
import * as XLSX from "xlsx";
import { supabase } from "@/integrations/supabase/client";
import { AppShell } from "@/components/AppShell";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Label } from "@/components/ui/label";
import {
  importAttendances,
  type RawExcelRow,
  type ImportReport,
} from "@/lib/api/import-attendances.functions";
import {
  consolidateAttendances,
  previewConsolidation,
  type ConsolidationReport,
} from "@/lib/api/consolidation.functions";
import { useCurrentProfile } from "@/hooks/use-current-profile";
import { isReadOnly, can, READ_ONLY_MESSAGE } from "@/lib/permissions";


export const Route = createFileRoute("/_authenticated/import")({
  ssr: false,
  component: ImportPage,
});

const HEADER_MAP: Record<keyof RawExcelRow, string[]> = {
  data_cadastro: ["data cadastro", "data de cadastro", "datacadastro"],
  tecnico: ["técnico", "tecnico"],
  wo: ["wo", "work order", "ordem", "ordem de servico"],
  os: ["os", "ordem de serviço", "service order"],
  contrato: ["contrato", "contract", "numero contrato", "número do contrato"],
  cod: ["cod"],
  endereco: ["endereço", "endereco", "destino", "endereço destino"],
  numero: ["numero", "número", "nro"],
  complemento: ["complemento"],
  bairro: ["bairro"],
  cidade: ["cidade", "municipio", "localidade", "cidade destino", "município"],
  uf: ["uf", "estado"],
  cep: ["cep"],
  inicio: ["início", "inicio", "hora inicio", "start"],
  fim: ["fim", "hora fim", "end"],
  tipo_os: ["tipo os", "tipo de os", "tipo", "tipo servico", "tipo de serviço", "tipo de servico", "tipo_os"],
};

function normalizeHeader(h: string): string {
  return h
    .toString()
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .trim();
}

function buildHeaderIndex(headers: string[]): Record<keyof RawExcelRow, number | null> {
  const normalized = headers.map(normalizeHeader);
  const out: Record<string, number | null> = {};
  for (const key of Object.keys(HEADER_MAP) as (keyof RawExcelRow)[]) {
    const aliases = HEADER_MAP[key].map(normalizeHeader);
    const idx = normalized.findIndex((h) => aliases.includes(h));
    out[key] = idx === -1 ? null : idx;
  }
  return out as Record<keyof RawExcelRow, number | null>;
}

function excelSerialToDate(serial: number): string {
  // Excel date serial (1900-based, com bug do 1900 leap)
  const ms = Math.round((serial - 25569) * 86400 * 1000);
  const d = new Date(ms);
  const y = d.getUTCFullYear();
  const m = String(d.getUTCMonth() + 1).padStart(2, "0");
  const day = String(d.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

function excelFractionToTime(fraction: number): string {
  const totalSec = Math.round(fraction * 86400);
  const h = Math.floor(totalSec / 3600);
  const m = Math.floor((totalSec % 3600) / 60);
  const s = totalSec % 60;
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

function cellToString(v: unknown, kind: "date" | "time" | "text"): string | null {
  if (v === null || v === undefined || v === "") return null;
  if (typeof v === "number") {
    if (kind === "date") return excelSerialToDate(v);
    if (kind === "time") {
      const frac = v - Math.floor(v);
      return excelFractionToTime(frac >= 0 ? frac : v);
    }
    return String(v);
  }
  return String(v).trim();
}

function ImportPage() {



  const navigate = useNavigate();
  const importFn = useServerFn(importAttendances);
  const consolidateFn = useServerFn(consolidateAttendances);
  const previewFn = useServerFn(previewConsolidation);
  const { data: profile } = useCurrentProfile();
  const readOnly = isReadOnly(profile);
  const canImport = can(profile, "import");
  const canConsolidate = can(profile, "consolidate");

  const [file, setFile] = useState<File | null>(null);
  const [loading, setLoading] = useState(false);
  const [consolidating, setConsolidating] = useState(false);
  const [report, setReport] = useState<ImportReport | null>(null);
  const [consolidationReport, setConsolidationReport] = useState<ConsolidationReport | null>(null);
  const [preview, setPreview] = useState<{ newRawCount: number; alreadyConsolidatedCount: number; discardedCount?: number } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [warnings, setWarnings] = useState<string[]>([]);
  const [consolidationStep, setConsolidationStep] = useState(0);
  const [elapsedMs, setElapsedMs] = useState(0);
  const [consolidationSuccess, setConsolidationSuccess] = useState<string | null>(null);
  const stepTimerRef = useRef<number | null>(null);
  const elapsedTimerRef = useRef<number | null>(null);

  // Carrega contadores de preview ao montar e após import/consolidação
  async function refreshPreview() {
    try { setPreview(await previewFn()); } catch {}
  }
  useEffect(() => { refreshPreview(); /* eslint-disable-next-line */ }, []);

  const CONSOLIDATION_STEPS = [
    "Preparando consolidação",
    "Verificando duplicidades",
    "Criando/atualizando endereços",
    "Criando visitas operacionais",
    "Vinculando OS às visitas",
    "Finalizando relatório",
  ];

  // Guard: avisar ao tentar sair da página enquanto consolidando
  useEffect(() => {
    if (!consolidating) return;
    const handler = (e: BeforeUnloadEvent) => {
      e.preventDefault();
      e.returnValue = "";
    };
    window.addEventListener("beforeunload", handler);
    return () => window.removeEventListener("beforeunload", handler);
  }, [consolidating]);

  // Cleanup timers ao desmontar
  useEffect(() => {
    return () => {
      if (stepTimerRef.current) window.clearInterval(stepTimerRef.current);
      if (elapsedTimerRef.current) window.clearInterval(elapsedTimerRef.current);
    };
  }, []);

  async function handleImport(e: React.FormEvent) {
    e.preventDefault();
    if (!file) return;
    setLoading(true);
    setError(null);
    setReport(null);
    setWarnings([]);

    try {
      const buf = await file.arrayBuffer();
      const wb = XLSX.read(buf, { type: "array", cellDates: false });
      const sheetName = wb.SheetNames[0];
      const sheet = wb.Sheets[sheetName];
      const aoa = XLSX.utils.sheet_to_json<unknown[]>(sheet, { header: 1, raw: true, defval: null });

      if (aoa.length < 2) {
        setError("Planilha vazia ou sem dados.");
        setLoading(false);
        return;
      }

      const headers = (aoa[0] as unknown[]).map((h) => (h ?? "").toString());
      const idx = buildHeaderIndex(headers);

      const missing = (Object.keys(idx) as (keyof RawExcelRow)[]).filter(
        (k) => idx[k] === null && k !== "os" && k !== "wo" && k !== "contrato" && k !== "uf" && k !== "tipo_os",
      );
      if (missing.length > 0) {
        setError(`Cabeçalhos obrigatórios não encontrados: ${missing.join(", ")}`);
        setLoading(false);
        return;
      }

      const rows: RawExcelRow[] = [];
      for (let i = 1; i < aoa.length; i++) {
        const r = aoa[i] as unknown[];
        if (!r || r.every((c) => c === null || c === "")) continue;
        rows.push({
          data_cadastro: cellToString(idx.data_cadastro != null ? r[idx.data_cadastro] : null, "date"),
          tecnico: cellToString(idx.tecnico != null ? r[idx.tecnico] : null, "text"),
          wo: cellToString(idx.wo != null ? r[idx.wo] : null, "text"),
          os: cellToString(idx.os != null ? r[idx.os] : null, "text"),
          contrato: cellToString(idx.contrato != null ? r[idx.contrato] : null, "text"),
          cod: cellToString(idx.cod != null ? r[idx.cod] : null, "text"),
          endereco: cellToString(idx.endereco != null ? r[idx.endereco] : null, "text"),
          numero: cellToString(idx.numero != null ? r[idx.numero] : null, "text"),
          complemento: cellToString(idx.complemento != null ? r[idx.complemento] : null, "text"),
          bairro: cellToString(idx.bairro != null ? r[idx.bairro] : null, "text"),
          cidade: cellToString(idx.cidade != null ? r[idx.cidade] : null, "text"),
          uf: cellToString(idx.uf != null ? r[idx.uf] : null, "text"),
          cep: cellToString(idx.cep != null ? r[idx.cep] : null, "text"),
          inicio: cellToString(idx.inicio != null ? r[idx.inicio] : null, "time"),
          fim: cellToString(idx.fim != null ? r[idx.fim] : null, "time"),
          tipo_os: cellToString(idx.tipo_os != null ? r[idx.tipo_os] : null, "text"),
        });
      }

      const result = await importFn({ data: { rows } });
      setReport(result);
      const combinedWarnings = [...(result.warnings || [])];
      if (result.invalidRowsDiscarded > 0) {
        combinedWarnings.push(`${result.invalidRowsDiscarded} linha(s) descartada(s) por dados estruturais obrigatórios faltando (técnico, endereço, data ou COD).`);
      }
      setWarnings(combinedWarnings);
      await refreshPreview();
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setLoading(false);
    }
  }

  async function handleConsolidate() {
    if (consolidating) return; // bloquear duplo clique
    setConsolidating(true);
    setError(null);
    setConsolidationReport(null);
    setConsolidationSuccess(null);
    setConsolidationStep(0);
    setElapsedMs(0);

    const startedAt = Date.now();
    elapsedTimerRef.current = window.setInterval(() => {
      setElapsedMs(Date.now() - startedAt);
    }, 200);

    // Avança etapas progressivamente (estimativa visual ~1.5s por etapa, para no penúltimo)
    stepTimerRef.current = window.setInterval(() => {
      setConsolidationStep((s) => (s < CONSOLIDATION_STEPS.length - 2 ? s + 1 : s));
    }, 1500);

    try {
      const result = await consolidateFn();
      setConsolidationReport(result);
      setConsolidationStep(CONSOLIDATION_STEPS.length - 1);
      setConsolidationSuccess(
        `Consolidação concluída em ${(result.durationMs / 1000).toFixed(2)}s — ${result.totalVisitsCreated} visitas criadas, ${result.totalVisitsReused} reutilizadas, ${result.discardedAlreadyConsolidatedWO} descartadas (WO já consolidada).`,
      );
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      if (stepTimerRef.current) {
        window.clearInterval(stepTimerRef.current);
        stepTimerRef.current = null;
      }
      if (elapsedTimerRef.current) {
        window.clearInterval(elapsedTimerRef.current);
        elapsedTimerRef.current = null;
      }
      setConsolidating(false);
      await refreshPreview();
    }
  }

  async function handleSignOut() {
    await supabase.auth.signOut();
    navigate({ to: "/auth" });
  }

  return (
    <AppShell>
      <main className="mx-auto max-w-4xl space-y-6 px-6 py-8">
        <header>
          <p className="text-[12px] font-bold uppercase tracking-[0.05em] text-muted-foreground">
            Entrada de Dados
          </p>
          <h1 className="mt-1 text-[24px] font-semibold leading-8 text-foreground">Importação</h1>
          <p className="mt-1 text-[14px] leading-5 text-muted-foreground">
            Carregue planilhas Connect/TOA e consolide os atendimentos do dia.
          </p>
        </header>
        {readOnly && (
          <div className="rounded-md border border-amber-300 bg-amber-50 px-3 py-2 text-sm text-amber-900">
            {READ_ONLY_MESSAGE}
          </div>
        )}
        {!readOnly && (!canImport || !canConsolidate) && (
          <div className="rounded-md border border-amber-200 bg-amber-50 px-3 py-2 text-sm text-amber-900">
            Seu perfil tem acesso parcial à importação. Algumas ações podem estar indisponíveis.
          </div>
        )}
        <Card>

          <CardHeader>
            <CardTitle>Importar planilha Connect/TOA</CardTitle>
            <CardDescription>
              O arquivo é processado linha a linha. Registros com COD vazio, "-" ou
              "0 - CONTRATO DESATRIBUÍDO" são descartados. Duplicatas (mesmo hash) são ignoradas.
            </CardDescription>
          </CardHeader>
          <CardContent>
            <form onSubmit={handleImport} className="space-y-4">
              <div className="space-y-2">
                <Label htmlFor="file">Arquivo (.xlsx)</Label>
                <Input
                  id="file"
                  type="file"
                  accept=".xlsx,.xls,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                  onChange={(e) => setFile(e.target.files?.[0] ?? null)}
                />
              </div>
              <Button type="submit" disabled={!file || loading || !canImport} title={!canImport ? READ_ONLY_MESSAGE : undefined}>
                {loading ? "Importando..." : "Importar"}
              </Button>

            </form>
            {error && <p className="mt-4 text-sm text-destructive">{error}</p>}
          </CardContent>
        </Card>

        {report && (
          <Card>
            <CardHeader>
              <CardTitle>Relatório da importação</CardTitle>
              <CardDescription>Processado em {(report.durationMs / 1000).toFixed(2)}s</CardDescription>
            </CardHeader>
            <CardContent>
              <dl className="grid grid-cols-2 gap-4 text-sm">
                <Stat label="Total de linhas do Excel" value={report.totalRows} />
                <Stat label="Importadas" value={report.imported} highlight />
                <Stat label="Ignoradas (duplicidade)" value={report.duplicatesIgnored} />
                <Stat label="Descartadas (COD inválido)" value={report.invalidCodDiscarded} />
                <Stat label="Descartadas (linha inválida)" value={report.invalidRowsDiscarded} />
                <Stat label="Técnicos criados" value={report.techniciansCreated} />
              </dl>
              {report.techniciansCreatedNames.length > 0 && (
                <div className="mt-6">
                  <h4 className="mb-2 text-sm font-medium">Novos técnicos criados:</h4>
                  <ul className="list-inside list-disc text-sm text-muted-foreground">
                    {report.techniciansCreatedNames.map((n) => (
                      <li key={n}>{n}</li>
                    ))}
                  </ul>
                </div>
              )}
              {warnings.map((w, i) => (
                <p key={i} className="mt-4 text-sm text-amber-600">{w}</p>
              ))}
            </CardContent>
          </Card>
        )}

        <Card>
          <CardHeader>
            <CardTitle>Consolidação de Visitas</CardTitle>
            <CardDescription>
              Transforma os atendimentos brutos importados em visitas operacionais consolidadas
              seguindo as regras de WO e agrupamento de técnico/endereço/horário.
            </CardDescription>
          </CardHeader>
          <CardContent>
            {preview && (
              <div className="mb-4 rounded-md border bg-muted/30 p-3 text-sm">
                <p>
                  <span className="font-semibold">{preview.newRawCount}</span> registro(s) novo(s) serão consolidados.
                </p>
                <p className="text-xs text-muted-foreground">
                  {preview.alreadyConsolidatedCount} registro(s) já consolidado(s) serão ignorado(s) — duplicidades descartadas na importação não são reprocessadas.
                </p>
                <p className="mt-1 text-xs text-amber-600">
                  A etapa de geocodificação pode demorar por limite do provedor (Nominatim/OSM).
                </p>
              </div>
            )}
            <Button
              variant="outline"
              onClick={handleConsolidate}
              disabled={consolidating || (preview?.newRawCount === 0) || !canConsolidate}
              title={!canConsolidate ? READ_ONLY_MESSAGE : undefined}
            >

              {consolidating
                ? "Consolidando..."
                : preview?.newRawCount === 0
                  ? "Nada a consolidar"
                  : `Rodar Consolidação${preview ? ` (${preview.newRawCount} novos)` : ""}`}
            </Button>


            {(consolidating || consolidationSuccess || (error && consolidationStep > 0)) && (
              <div className="mt-6 rounded-lg border p-4 space-y-3">
                <div className="flex items-center justify-between">
                  <h4 className="text-sm font-medium">
                    {consolidating
                      ? "Processando consolidação..."
                      : error
                        ? "Consolidação falhou"
                        : "Consolidação concluída"}
                  </h4>
                  <span className="text-xs text-muted-foreground tabular-nums">
                    Tempo decorrido: {(elapsedMs / 1000).toFixed(1)}s
                  </span>
                </div>

                <Progress
                  value={
                    consolidating
                      ? ((consolidationStep + 1) / CONSOLIDATION_STEPS.length) * 100
                      : error
                        ? ((consolidationStep + 1) / CONSOLIDATION_STEPS.length) * 100
                        : 100
                  }
                />

                <ol className="space-y-1 text-sm">
                  {CONSOLIDATION_STEPS.map((label, i) => {
                    const done = !consolidating && !error ? true : i < consolidationStep;
                    const current = consolidating && i === consolidationStep;
                    return (
                      <li
                        key={label}
                        className={`flex items-center gap-2 ${
                          done
                            ? "text-foreground"
                            : current
                              ? "text-primary font-medium"
                              : "text-muted-foreground"
                        }`}
                      >
                        <span className="inline-block w-5 text-center">
                          {done ? "✓" : current ? "•" : "○"}
                        </span>
                        <span>
                          {i + 1}. {label}
                          {current && "..."}
                        </span>
                      </li>
                    );
                  })}
                </ol>

                {consolidating && (
                  <p className="text-xs text-amber-600">
                    Não feche ou recarregue esta página enquanto o processo está em andamento.
                  </p>
                )}
                {consolidationSuccess && (
                  <p className="text-sm font-medium text-green-600">{consolidationSuccess}</p>
                )}
              </div>
            )}

            {consolidationReport && (
              <div className="mt-6 space-y-4">
                <h4 className="text-sm font-medium">Relatório da Consolidação:</h4>
                <dl className="grid grid-cols-2 gap-4 text-sm">
                  <Stat label="Registros novos processados" value={consolidationReport.totalRawProcessed} highlight />
                  <Stat label="Ignorados (já consolidados)" value={consolidationReport.alreadyConsolidatedSkipped} />
                  <Stat label="Visitas criadas (novas)" value={consolidationReport.totalVisitsCreated} highlight />
                  <Stat label="Visitas reutilizadas (idempotência)" value={consolidationReport.totalVisitsReused} />
                  <Stat label="Endereços criados" value={consolidationReport.addressesCreated} />
                  <Stat label="Endereços reutilizados" value={consolidationReport.addressesReused} />
                  <Stat label="Vínculos atualizados" value={consolidationReport.linksUpdated} />
                  <Stat label="Descartados (WO já consolidada em outro técnico/data)" value={consolidationReport.discardedAlreadyConsolidatedWO} />
                  <Stat label="Anomalias detectadas (>10 OS)" value={consolidationReport.totalAnomalies} />
                  <div className="rounded-lg border p-3">
                    <dt className="text-xs text-muted-foreground">Tempo de processamento</dt>
                    <dd className="mt-1 text-2xl font-semibold">
                      {(consolidationReport.durationMs / 1000).toFixed(2)}s
                    </dd>
                  </div>
                </dl>
              </div>
            )}

            {error && !consolidating && (
              <p className="mt-4 text-sm text-destructive">Erro: {error}</p>
            )}
          </CardContent>
        </Card>
      </main>
    </AppShell>
  );
}

function Stat({ label, value, highlight }: { label: string; value: number; highlight?: boolean }) {
  return (
    <div className="rounded-lg border p-3">
      <dt className="text-xs text-muted-foreground">{label}</dt>
      <dd className={`mt-1 text-2xl font-semibold ${highlight ? "text-primary" : ""}`}>{value}</dd>
    </div>
  );
}
