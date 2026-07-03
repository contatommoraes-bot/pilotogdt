import { auth, defineMcp } from "@lovable.dev/mcp-js";
import listTechnicians from "./tools/list-technicians";
import listRoutes from "./tools/list-routes";
import whoami from "./tools/whoami";

const projectRef = import.meta.env.VITE_SUPABASE_PROJECT_ID ?? "project-ref-unset";

export default defineMcp({
  name: "gdt-mcp",
  title: "GDT — Gestão de Deslocamento",
  version: "0.1.0",
  instructions:
    "Ferramentas de consulta ao GDT (Gestão de Deslocamento de Técnicos). " +
    "Use `whoami` para identificar o usuário conectado, `list_technicians` " +
    "para listar técnicos visíveis ao perfil, e `list_routes` para consultar " +
    "rotas de um dia. Todas as operações respeitam o escopo do perfil (RLS).",
  auth: auth.oauth.issuer({
    issuer: `https://${projectRef}.supabase.co/auth/v1`,
    acceptedAudiences: "authenticated",
  }),
  tools: [whoami, listTechnicians, listRoutes],
});
