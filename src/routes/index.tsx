import { createFileRoute, Link } from "@tanstack/react-router";

export const Route = createFileRoute("/")({
  head: () => ({
    meta: [
      { title: "GDT v2 — Auditoria de Deslocamento" },
      { name: "description", content: "Sistema de auditoria de deslocamento operacional." },
    ],
  }),
  component: Index,
});

function Index() {
  return (
    <div className="flex min-h-screen items-center justify-center bg-background px-4">
      <div className="max-w-md text-center">
        <h1 className="text-3xl font-bold tracking-tight">GDT v2</h1>
        <p className="mt-2 text-sm text-muted-foreground">
          Sistema de auditoria de deslocamento operacional.
        </p>
        <div className="mt-6 flex justify-center gap-3">
          <Link
            to="/auth"
            className="inline-flex items-center justify-center rounded-md bg-primary px-4 py-2 text-sm font-medium text-primary-foreground transition-colors hover:bg-primary/90"
          >
            Entrar
          </Link>
          <Link
            to="/import"
            className="inline-flex items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-medium text-foreground transition-colors hover:bg-accent"
          >
            Ir para importação
          </Link>
          <Link
            to="/routes"
            className="inline-flex items-center justify-center rounded-md bg-green-600 px-4 py-2 text-sm font-medium text-white transition-colors hover:bg-green-700"
          >
            Rotas do Dia
          </Link>
          <Link
            to="/phase5-test"
            className="inline-flex items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-medium text-foreground transition-colors hover:bg-accent"
          >
            Teste Fase 5
          </Link>
          <Link
            to="/technicians-base"
            className="inline-flex items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-medium text-foreground transition-colors hover:bg-accent"
          >
            Cadastro de Base
          </Link>
          <Link
            to="/consolidated-routes"
            className="inline-flex items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-medium text-foreground transition-colors hover:bg-accent"
          >
            Consolidado
          </Link>
        </div>
      </div>
    </div>
  );
}
